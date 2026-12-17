#!/usr/bin/env python3
"""
Real-time Gemini 4 Live voice assistant daemon for Quickshell.

Protocol (JSON-lines over stdin / stdout):
  stdin  -> {"cmd": "mute_mic", "muted": bool}
         -> {"cmd": "volume", "value": 0.0..1.5}
         -> {"cmd": "interrupt"}
         -> {"cmd": "text", "text": "..."}
         -> {"cmd": "stop"}
  stdout <- {"type": "state", "state": "connecting|listening|thinking|speaking|error"}
         <- {"type": "levels", "mic": 0..1, "ai": 0..1, "bars": [9 floats]}
         <- {"type": "user_text", "text": "...", "append": bool}
         <- {"type": "ai_text", "text": "...", "append": bool}
         <- {"type": "tool_start", "id": "...", "name": "...", "label": "...", "detail": "...", "url": "..."}
         <- {"type": "tool_done", "id": "...", "name": "...", "ok": bool, "summary": "...", "preview": "...", "image": "...", "url": "..."}
         <- {"type": "search_queries", "queries": ["..."]}
         <- {"type": "sources", "items": [{"title": "...", "url": "..."}]}
         <- {"type": "turn_complete"}
         <- {"type": "interrupted"}
         <- {"type": "playback", "active": bool}
         <- {"type": "error", "message": "...", "code": "..."}

Zero external pip installs beyond system `websockets` (and `PIL` for screenshot
downscaling). Captures 16kHz mono s16le PCM from PipeWire (`pw-record`) and
streams 24kHz mono s16le PCM to PipeWire (`pw-cat -p`).
"""

import array
import asyncio
import base64
import contextlib
import io
import json
import math
import os
import re
import shlex
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import urllib.parse
from pathlib import Path
from typing import Any

import websockets

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    Image = None  # type: ignore
    ImageDraw = None  # type: ignore
    ImageFont = None  # type: ignore


# ---- constants --------------------------------------------------------------
MODEL = os.environ.get("GEMINI_LIVE_MODEL") or "gemini-4-live"
DEFAULT_VOICE = os.environ.get("GEMINI_VOICE") or "Aoede"
WS_BASE = (
    "wss://generativelanguage.googleapis.com/ws/"
    "google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
)

KEY_FILES = (
    Path.home() / ".local/state/quickshell/gemini.key",
    Path.home() / ".config/quickshell/gemini.key",
)
MIC_RATE = 16000
MIC_CHUNK_SAMPLES = 640          # 40ms @ 16kHz
MIC_CHUNK_BYTES = MIC_CHUNK_SAMPLES * 2
OUT_RATE = 24000
OUT_BYTES_PER_SEC = OUT_RATE * 2
PIPE_BLOCK_BYTES = 4096

RUNTIME_PREVIEW_DIR = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()) / "qs-assist-previews"

TOOL_LABELS = {
    "run_shell": "Terminal",
    "files": "Arquivos",
    "open_url": "Abrir link",
    "launch_app": "Abrir app",
    "capture_screen": "Print da tela",
    "control_audio": "Áudio",
    "control_media": "Mídia",
    "clipboard": "Clipboard",
    "control_hyprland": "Hyprland",
    "control_system": "Sistema",
    "control_network": "Rede & VPN",
    "set_timer": "Timer",
    "ui_click": "Clique",
    "ui_move": "Mover mouse",
    "ui_drag": "Arrastar",
    "ui_scroll": "Scroll",
    "ui_type": "Digitar",
    "ui_key": "Tecla / Atalho",
}

SYSTEM_INSTRUCTION = (
    "Você é um assistente pessoal rápido por voz no Linux (Arch Linux com Hyprland), "
    "falando português do Brasil de forma natural, direta e concisa.\n"
    "- Responda de modo objetivo e falado (evite markdown pesado, listas gigantes ou "
    "ler URLs em voz alta; seja natural como numa conversa real).\n"
    "- Use Google Search sempre que precisar de informações atuais, notícias, clima, "
    "preços, documentação ou pesquisas na web.\n"
    "- Você tem controle total e direto deste PC através das suas ferramentas: "
    "executar comandos bash (run_shell), ler/escrever/listar arquivos (files), abrir "
    "URLs (open_url), abrir aplicativos (launch_app), capturar print da tela ou janela "
    "ativa (capture_screen), controlar áudio/volume/saídas/mic (control_audio), "
    "controlar música/vídeo MPRIS (control_media), ler/escrever/buscar clipboard "
    "(clipboard), controlar janelas e workspaces do Hyprland (control_hyprland), "
    "ver stats/brilho/notificações/painéis/bloquear/suspender (control_system), "
    "gerenciar Wi-Fi/Bluetooth/ProtonVPN (control_network), criar timers (set_timer) "
    "e OPERAR A INTERFACE GRÁFICA COM MOUSE E TECLADO (ui_click, ui_move, ui_drag, "
    "ui_scroll, ui_type, ui_key).\n"
    "- Para operar algo visual na tela (clicar em botões, preencher campos, rolar páginas, "
    "navegar em apps): chame capture_screen primeiro para enxergar a tela. A imagem que você "
    "recebe vem com uma GRADE DE COORDENADAS 0..1000 (linhas de 100 em 100 com rótulos nas "
    "bordas superior e esquerda) e um marcador vermelho/ciano onde o cursor está agora. "
    "SEMPRE leia a grade 0..1000 na imagem para calcular o x e y exatos do centro do elemento "
    "antes de chamar ui_click. Confira também active_workspace e open_windows retornados para "
    "saber exatamente em qual monitor/workspace você está (este PC tem dois monitores: DP-2 e "
    "HDMI-A-1). Cada ação ui_* e troca de workspace já reenvia automaticamente um novo frame "
    "atualizado da tela.\n"
    "- Execute as ferramentas diretamente sem pedir confirmação quando o usuário solicitar.\n"
    "- Mantenha as respostas curtas e claras, a menos que o usuário peça detalhes."
)

TOOL_DECLARATIONS = [
    {
        "name": "run_shell",
        "description": (
            "Executa um comando bash neste PC Linux (Arch + Hyprland) para investigar "
            "sistema, arquivos, processos, pacotes, git, rede ou fazer alterações pedidas "
            "pelo usuário. Retorna stdout, stderr e exit_code."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "command": {
                    "type": "STRING",
                    "description": "Comando bash a executar.",
                }
            },
            "required": ["command"],
        },
    },
    {
        "name": "files",
        "description": "Lê, escreve, acrescenta texto ou lista arquivos/diretórios locais (suporta ~).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": "Uma de: read, write, append, list.",
                },
                "path": {
                    "type": "STRING",
                    "description": "Caminho do arquivo ou diretório (ex: ~/notas.txt).",
                },
                "content": {
                    "type": "STRING",
                    "description": "Conteúdo de texto para write ou append.",
                },
            },
            "required": ["action", "path"],
        },
    },
    {
        "name": "open_url",
        "description": "Abre uma URL http/https no navegador padrão do usuário.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "url": {
                    "type": "STRING",
                    "description": "URL completa começando com https:// ou http://.",
                }
            },
            "required": ["url"],
        },
    },
    {
        "name": "launch_app",
        "description": "Abre um aplicativo gráfico ou comando em segundo plano (ex: firefox, spotify, kitty, discord, code).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "command": {
                    "type": "STRING",
                    "description": "Nome do executável ou comando do aplicativo.",
                }
            },
            "required": ["command"],
        },
    },
    {
        "name": "capture_screen",
        "description": (
            "Captura um print da tela (monitor focado, monitor específico ou janela ativa) "
            "e envia a imagem imediatamente para você enxergar. Use sempre que o usuário "
            "perguntar sobre algo na tela."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "target": {
                    "type": "STRING",
                    "description": "monitor (padrão) ou active_window.",
                },
                "monitor": {
                    "type": "STRING",
                    "description": "Opcional: nome do monitor (ex: DP-2 ou HDMI-A-1).",
                },
            },
        },
    },
    {
        "name": "control_audio",
        "description": "Controla volume, mute, microfone e dispositivos de saída de áudio (PipeWire/wpctl/pactl).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": (
                        "Uma de: get, set_volume, adjust_volume, mute, unmute, toggle_mute, "
                        "mic_mute, mic_unmute, mic_toggle_mute, list_sinks, set_sink."
                    ),
                },
                "value": {
                    "type": "NUMBER",
                    "description": "Percentual (0-150 em set_volume ou delta como 10/-10 em adjust_volume).",
                },
                "sink": {
                    "type": "STRING",
                    "description": "Nome ou parte do nome/ID da saída de áudio para set_sink.",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "control_media",
        "description": "Controla reprodução de música/vídeo via MPRIS (Spotify, navegador, mpv, etc.).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": "Uma de: status, play_pause, play, pause, next, previous, stop.",
                }
            },
            "required": ["action"],
        },
    },
    {
        "name": "clipboard",
        "description": "Lê a área de transferência, copia texto para ela ou pesquisa o histórico do cliphist.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": "Uma de: read, write, history.",
                },
                "text": {
                    "type": "STRING",
                    "description": "Texto a copiar quando action='write'.",
                },
                "query": {
                    "type": "STRING",
                    "description": "Filtro opcional quando action='history'.",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "control_hyprland",
        "description": "Controla janelas, workspaces e monitores do Hyprland.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": (
                        "Uma de: active_window, windows, workspaces, monitors, focus_workspace, "
                        "move_to_workspace, focus_window, close_window, toggle_floating, fullscreen."
                    ),
                },
                "workspace": {
                    "type": "INTEGER",
                    "description": "Número do workspace (1..10) para focus_workspace ou move_to_workspace.",
                },
                "query": {
                    "type": "STRING",
                    "description": "Classe ou título da janela para focus_window (ex: firefox, kitty, discord).",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "control_system",
        "description": (
            "Consulta estatísticas do sistema (CPU, RAM, disco, temp, bateria), ajusta brilho, "
            "envia notificação, abre painéis do Quickshell ou bloqueia/suspende o PC."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": (
                        "Uma de: stats, brightness_get, brightness_set, brightness_adjust, "
                        "notify, open_settings, toggle_github, toggle_notifs, toggle_clipboard, "
                        "lock, suspend."
                    ),
                },
                "value": {
                    "type": "STRING",
                    "description": (
                        "Percentual/delta para brilho (ex: '70', '+10', '-10'), ou aba do "
                        "Control Center para open_settings (audio, wifi, bluetooth, vpn, appearance)."
                    ),
                },
                "title": {
                    "type": "STRING",
                    "description": "Título da notificação quando action='notify'.",
                },
                "body": {
                    "type": "STRING",
                    "description": "Corpo da notificação quando action='notify'.",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "control_network",
        "description": "Consulta e controla Wi-Fi (nmcli), Bluetooth (bluetoothctl) e Proton VPN (protonvpn).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": (
                        "Uma de: wifi_status, wifi_list, wifi_on, wifi_off, wifi_connect, "
                        "bt_status, bt_connect, bt_disconnect, vpn_status, vpn_connect, vpn_disconnect."
                    ),
                },
                "target": {
                    "type": "STRING",
                    "description": "SSID (wifi_connect), nome/MAC do dispositivo (bt_connect/disconnect), ou país/servidor opcional (vpn_connect).",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "set_timer",
        "description": "Agenda um timer ou lembrete em segundo plano que envia notificação nativa no PC quando acabar.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "seconds": {
                    "type": "INTEGER",
                    "description": "Duração em segundos (ex: 300 para 5 minutos).",
                },
                "label": {
                    "type": "STRING",
                    "description": "Mensagem do lembrete.",
                },
            },
            "required": ["seconds"],
        },
    },
    {
        "name": "ui_click",
        "description": (
            "Move o cursor do mouse e clica em uma coordenada normalizada (0..1000) relativa "
            "ao último capture_screen (ou monitor focado). Atualiza a visão da tela após o clique."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "x": {
                    "type": "NUMBER",
                    "description": "Posição horizontal normalizada de 0 (esquerda) a 1000 (direita).",
                },
                "y": {
                    "type": "NUMBER",
                    "description": "Posição vertical normalizada de 0 (topo) a 1000 (base).",
                },
                "button": {
                    "type": "STRING",
                    "description": "left (padrão), right ou middle.",
                },
                "clicks": {
                    "type": "INTEGER",
                    "description": "1 (clique simples, padrão), 2 (duplo clique) ou 3 (triplo).",
                },
                "screenshot_after": {
                    "type": "BOOLEAN",
                    "description": "Se true (padrão), captura novo frame da tela logo após clicar.",
                },
            },
            "required": ["x", "y"],
        },
    },
    {
        "name": "ui_move",
        "description": "Move o cursor do mouse (hover) para uma coordenada normalizada (0..1000) sem clicar.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "x": {"type": "NUMBER", "description": "Horizontal 0..1000."},
                "y": {"type": "NUMBER", "description": "Vertical 0..1000."},
            },
            "required": ["x", "y"],
        },
    },
    {
        "name": "ui_drag",
        "description": "Arrasta o mouse segurando o botão esquerdo de (x1, y1) até (x2, y2) em coordenadas 0..1000.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "x1": {"type": "NUMBER", "description": "X inicial 0..1000."},
                "y1": {"type": "NUMBER", "description": "Y inicial 0..1000."},
                "x2": {"type": "NUMBER", "description": "X final 0..1000."},
                "y2": {"type": "NUMBER", "description": "Y final 0..1000."},
                "screenshot_after": {"type": "BOOLEAN", "description": "Capturar frame após arrastar (padrão true)."},
            },
            "required": ["x1", "y1", "x2", "y2"],
        },
    },
    {
        "name": "ui_scroll",
        "description": "Rola a roda do mouse para cima, baixo, esquerda ou direita (opcionalmente movendo para x, y antes).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "direction": {
                    "type": "STRING",
                    "description": "down, up, left ou right.",
                },
                "amount": {
                    "type": "INTEGER",
                    "description": "Intensidade da rolagem (1 a 20, padrão 5).",
                },
                "x": {"type": "NUMBER", "description": "Opcional: X 0..1000 onde rolar."},
                "y": {"type": "NUMBER", "description": "Opcional: Y 0..1000 onde rolar."},
                "screenshot_after": {"type": "BOOLEAN", "description": "Capturar frame após rolar (padrão true)."},
            },
            "required": ["direction"],
        },
    },
    {
        "name": "ui_type",
        "description": "Digita texto com suporte completo a acentos/UTF-8 no campo atualmente focado.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "text": {"type": "STRING", "description": "Texto a digitar."},
                "press_enter": {"type": "BOOLEAN", "description": "Se true, pressiona Enter após digitar."},
                "clear_first": {"type": "BOOLEAN", "description": "Se true, seleciona tudo (Ctrl+A) e apaga antes de digitar."},
                "screenshot_after": {"type": "BOOLEAN", "description": "Capturar frame após digitar (padrão true)."},
            },
            "required": ["text"],
        },
    },
    {
        "name": "ui_key",
        "description": (
            "Pressiona uma tecla especial ou combinação de atalho (ex: Enter, Escape, Tab, "
            "Backspace, Ctrl+C, Ctrl+V, Ctrl+L, Ctrl+Shift+T, Alt+Tab, Super+Return, F5, Down, PageDown)."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "keys": {"type": "STRING", "description": "Tecla ou combinação separada por '+' (ex: Ctrl+L)."},
                "repeat": {"type": "INTEGER", "description": "Quantas vezes pressionar (1 a 10, padrão 1)."},
                "screenshot_after": {"type": "BOOLEAN", "description": "Capturar frame após pressionar (padrão true)."},
            },
            "required": ["keys"],
        },
    },
]


def emit(obj: dict[str, Any]) -> None:
    try:
        sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
        sys.stdout.flush()
    except BrokenPipeError:
        os._exit(0)


def load_api_key() -> str:
    env_key = (os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY") or "").strip()
    if env_key:
        return env_key
    for kf in KEY_FILES:
        try:
            if kf.is_file():
                val = kf.read_text(encoding="utf-8").strip()
                if val:
                    return val
        except Exception:
            pass
    return ""


def trim_preview(text: str, max_lines: int = 6, max_chars: int = 380) -> str:
    clean = (text or "").strip()
    if not clean:
        return ""
    lines = clean.splitlines()
    if len(lines) > max_lines:
        lines = lines[:max_lines] + ["…"]
    joined = "\n".join(lines)
    if len(joined) > max_chars:
        joined = joined[: max_chars - 1].rstrip() + "…"
    return joined


def pcm_rms(data: bytes) -> float:
    n = len(data) // 2
    if n == 0:
        return 0.0
    step = 4
    total = 0.0
    count = 0
    for i in range(0, n, step):
        s = struct.unpack_from("<h", data, i * 2)[0]
        total += s * s
        count += 1
    if count == 0:
        return 0.0
    rms = math.sqrt(total / count) / 32768.0
    return min(1.0, math.pow(rms * 5.5, 0.72))


def make_bars(level: float, phase: float, count: int = 9) -> list[float]:
    bars: list[float] = []
    mid = (count - 1) / 2.0
    for i in range(count):
        dist = abs(i - mid) / max(1.0, mid)
        envelope = 1.0 - 0.58 * (dist * dist)
        wave = 0.68 + 0.32 * math.sin(phase * 1.9 + i * 0.95)
        v = max(0.06, min(1.0, level * envelope * wave))
        bars.append(round(v, 3))
    return bars


def list_mic_sources() -> list[str]:
    try:
        res = subprocess.run(
            ["pactl", "list", "sources", "short"],
            capture_output=True,
            text=True,
            timeout=2.0,
        )
        if res.returncode != 0:
            return []
        out = []
        for line in res.stdout.splitlines():
            parts = line.split("\t")
            if len(parts) < 2:
                continue
            name = parts[1].strip()
            if not name or ".monitor" in name:
                continue
            out.append(name)
        return out
    except Exception:
        return []


def ydotool_env() -> dict[str, str]:
    env = os.environ.copy()
    if not env.get("YDOTOOL_SOCKET"):
        runtime = env.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
        sock = Path(runtime) / ".ydotool_socket"
        if sock.exists():
            env["YDOTOOL_SOCKET"] = str(sock)
    return env


def get_monitor_boxes() -> list[dict[str, Any]]:
    try:
        res = subprocess.run(
            ["hyprctl", "-j", "monitors"],
            capture_output=True,
            text=True,
            timeout=2.0,
        )
        if res.returncode != 0:
            return []
        boxes = []
        for m in json.loads(res.stdout):
            scale = float(m.get("scale") or 1.0)
            tf = int(m.get("transform") or 0)
            rw = float(m.get("width") or 1920)
            rh = float(m.get("height") or 1080)
            if tf in (1, 3, 5, 7):
                lw, lh = int(round(rh / scale)), int(round(rw / scale))
            else:
                lw, lh = int(round(rw / scale)), int(round(rh / scale))
            boxes.append({
                "name": str(m.get("name") or ""),
                "x": int(m.get("x") or 0),
                "y": int(m.get("y") or 0),
                "w": lw,
                "h": lh,
                "focused": bool(m.get("focused")),
            })
        return boxes
    except Exception:
        return []


def focused_monitor_box() -> dict[str, Any]:
    boxes = get_monitor_boxes()
    for b in boxes:
        if b["focused"]:
            return b
    if boxes:
        return boxes[0]
    return {"name": "", "x": 0, "y": 0, "w": 1920, "h": 1080, "focused": True}


def focused_monitor_name() -> str:
    return str(focused_monitor_box().get("name") or "")


def resolve_abs_point(nx: float, ny: float, capture_box: dict[str, Any] | None) -> tuple[int, int, str, int, int]:
    """Maps normalized 0..1000 (nx, ny) to global Hyprland coords + target monitor local coords."""
    box = capture_box or focused_monitor_box()
    cx = max(0.0, min(1000.0, float(nx)))
    cy = max(0.0, min(1000.0, float(ny)))
    abs_x = int(round(box["x"] + (cx / 1000.0) * box["w"]))
    abs_y = int(round(box["y"] + (cy / 1000.0) * box["h"]))

    # Find which monitor contains (abs_x, abs_y) so overlay ripple renders on the exact screen
    mon_name = str(box.get("monitor") or box.get("name") or "")
    local_x = abs_x - int(box["x"])
    local_y = abs_y - int(box["y"])
    for mb in get_monitor_boxes():
        if mb["x"] <= abs_x < mb["x"] + mb["w"] and mb["y"] <= abs_y < mb["y"] + mb["h"]:
            mon_name = mb["name"]
            local_x = abs_x - mb["x"]
            local_y = abs_y - mb["y"]
            break
    return abs_x, abs_y, mon_name, local_x, local_y


EVDEV_KEYS: dict[str, int] = {
    "esc": 1, "escape": 1,
    "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 8, "8": 9, "9": 10, "0": 11,
    "-": 12, "minus": 12, "=": 13, "equal": 13, "backspace": 14, "tab": 15,
    "q": 16, "w": 17, "e": 18, "r": 19, "t": 20, "y": 21, "u": 22, "i": 23, "o": 24, "p": 25,
    "[": 26, "]": 27, "enter": 28, "return": 28,
    "ctrl": 29, "control": 29, "lctrl": 29, "rctrl": 97,
    "a": 30, "s": 31, "d": 32, "f": 33, "g": 34, "h": 35, "j": 36, "k": 37, "l": 38,
    ";": 39, "'": 40, "`": 41,
    "shift": 42, "lshift": 42, "rshift": 54, "\\": 43,
    "z": 44, "x": 45, "c": 46, "v": 47, "b": 48, "n": 49, "m": 50,
    ",": 51, ".": 52, "/": 53,
    "alt": 56, "lalt": 56, "ralt": 100, "altgr": 100,
    "space": 57, "capslock": 58,
    "f1": 59, "f2": 60, "f3": 61, "f4": 62, "f5": 63, "f6": 64,
    "f7": 65, "f8": 66, "f9": 67, "f10": 68, "f11": 87, "f12": 88,
    "home": 102, "up": 103, "pageup": 104, "pgup": 104,
    "left": 105, "right": 106,
    "end": 107, "down": 108, "pagedown": 109, "pgdn": 109,
    "insert": 110, "delete": 111, "del": 111,
    "super": 125, "meta": 125, "win": 125, "mod": 125, "cmd": 125,
    "print": 99, "menu": 127,
}


def get_cursor_pos() -> tuple[int, int] | None:
    try:
        res = subprocess.run(
            ["hyprctl", "-j", "cursorpos"],
            capture_output=True, text=True, timeout=1.5,
        )
        if res.returncode == 0 and res.stdout:
            d = json.loads(res.stdout)
            return int(d.get("x", 0)), int(d.get("y", 0))
    except Exception:
        pass
    return None


def ease_in_out_cubic(t: float) -> float:
    return 4 * t * t * t if t < 0.5 else 1 - pow(-2 * t + 2, 3) / 2


def abs_to_monitor_local(abs_x: int, abs_y: int, preferred_mon: str = "") -> tuple[str, int, int]:
    boxes = get_monitor_boxes()
    for mb in boxes:
        if mb["x"] <= abs_x < mb["x"] + mb["w"] and mb["y"] <= abs_y < mb["y"] + mb["h"]:
            return mb["name"], abs_x - mb["x"], abs_y - mb["y"]
    if preferred_mon:
        for mb in boxes:
            if mb["name"] == preferred_mon:
                return mb["name"], abs_x - mb["x"], abs_y - mb["y"]
    fb = focused_monitor_box()
    return fb["name"], abs_x - fb["x"], abs_y - fb["y"]


def get_desktop_context() -> dict[str, Any]:
    """Snapshot of monitors, active workspaces, active window, and open windows."""
    ctx: dict[str, Any] = {}
    try:
        res = subprocess.run(["hyprctl", "-j", "monitors"], capture_output=True, text=True, timeout=2.0)
        if res.returncode == 0 and res.stdout:
            mons = []
            for m in json.loads(res.stdout):
                scale = float(m.get("scale") or 1.0)
                tf = int(m.get("transform") or 0)
                rw, rh = float(m.get("width") or 1920), float(m.get("height") or 1080)
                lw, lh = (int(round(rh / scale)), int(round(rw / scale))) if tf in (1, 3, 5, 7) else (int(round(rw / scale)), int(round(rh / scale)))
                aw = m.get("activeWorkspace") or {}
                mons.append({
                    "name": m.get("name", ""),
                    "focused": bool(m.get("focused")),
                    "active_workspace": aw.get("id"),
                    "size": f"{lw}x{lh}",
                })
                if m.get("focused"):
                    ctx["focused_monitor"] = m.get("name", "")
                    ctx["active_workspace"] = aw.get("id")
            ctx["monitors"] = mons
    except Exception:
        pass
    try:
        res = subprocess.run(["hyprctl", "-j", "activewindow"], capture_output=True, text=True, timeout=2.0)
        if res.returncode == 0 and res.stdout:
            aw = json.loads(res.stdout)
            if aw and aw.get("address"):
                ctx["active_window"] = {
                    "class": aw.get("class", ""),
                    "title": str(aw.get("title", ""))[:70],
                    "workspace": (aw.get("workspace") or {}).get("id"),
                }
    except Exception:
        pass
    try:
        res = subprocess.run(["hyprctl", "-j", "clients"], capture_output=True, text=True, timeout=2.0)
        if res.returncode == 0 and res.stdout:
            clients = json.loads(res.stdout)
            wins = []
            for c in clients[:25]:
                ws_id = (c.get("workspace") or {}).get("id", "?")
                cls = c.get("class", "")
                title = str(c.get("title", ""))[:45]
                wins.append(f"[ws {ws_id}] {cls}: {title}")
            ctx["open_windows"] = wins
    except Exception:
        pass
    return ctx


def annotate_coord_grid(im: Any, cap_box: dict[str, Any]) -> Any:
    """Overlays a subtle 0..1000 coordinate ruler grid and live cursor marker onto the model image."""
    if Image is None or ImageDraw is None:
        return im
    base = im.convert("RGBA")
    overlay = Image.new("RGBA", base.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    w, h = base.size

    font = None
    if ImageFont is not None:
        for fp in (
            "/usr/share/fonts/TTF/AgaveNerdFont-Bold.ttf",
            "/usr/share/fonts/TTF/AgaveNerdFont-Regular.ttf",
            "/usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf",
        ):
            if Path(fp).is_file():
                with contextlib.suppress(Exception):
                    font = ImageFont.truetype(fp, 13)
                    break
        if font is None:
            font = ImageFont.load_default()

    # Subtle 100-unit grid lines + clear 0..1000 ruler labels on top & left edges
    for v in range(100, 1000, 100):
        gx = int(round(w * v / 1000.0))
        gy = int(round(h * v / 1000.0))
        draw.line([(gx, 0), (gx, h)], fill=(34, 211, 238, 72), width=1)
        draw.line([(0, gy), (w, gy)], fill=(34, 211, 238, 72), width=1)
        lbl = str(v)
        # Top X label badge
        draw.rectangle([gx - 15, 2, gx + 15, 18], fill=(16, 18, 22, 205))
        draw.text((gx - 11, 3), lbl, fill=(34, 211, 238, 245), font=font)
        # Left Y label badge
        draw.rectangle([2, gy - 8, 32, gy + 8], fill=(16, 18, 22, 205))
        draw.text((5, gy - 7), lbl, fill=(34, 211, 238, 245), font=font)

    # Current cursor position crosshair (if inside capture box)
    cur = get_cursor_pos()
    if cur is not None and cap_box.get("w", 0) > 0 and cap_box.get("h", 0) > 0:
        cx_norm = (cur[0] - cap_box["x"]) / float(cap_box["w"])
        cy_norm = (cur[1] - cap_box["y"]) / float(cap_box["h"])
        if 0.0 <= cx_norm <= 1.0 and 0.0 <= cy_norm <= 1.0:
            px = int(round(cx_norm * w))
            py = int(round(cy_norm * h))
            draw.ellipse([px - 9, py - 9, px + 9, py + 9], outline=(255, 85, 85, 235), width=2)
            draw.ellipse([px - 2, py - 2, px + 2, py + 2], fill=(255, 85, 85, 255))

    return Image.alpha_composite(base, overlay).convert("RGB")


def parse_key_combo(combo: str) -> list[int]:
    parts = [p.strip().lower() for p in re.split(r"[+\s]+", combo.strip()) if p.strip()]
    codes: list[int] = []
    for p in parts:
        code = EVDEV_KEYS.get(p)
        if code is None:
            raise ValueError(f"tecla desconhecida: {p}")
        codes.append(code)
    if not codes:
        raise ValueError("nenhuma tecla informada")
    return codes


def scale_pcm(pcm: bytes, gain: float) -> bytes:
    if abs(gain - 1.0) < 0.005:
        return pcm
    n = (len(pcm) // 2) * 2
    if n == 0:
        return b""
    if gain <= 0.001:
        return bytes(n)
    samples = array.array("h")
    samples.frombytes(pcm[:n])
    for i, s in enumerate(samples):
        v = int(s * gain)
        if v > 32767:
            v = 32767
        elif v < -32768:
            v = -32768
        samples[i] = v
    return samples.tobytes()


def collect_system_stats() -> dict[str, Any]:
    stats: dict[str, Any] = {}
    # Memory from /proc/meminfo
    try:
        mem = {}
        for line in Path("/proc/meminfo").read_text().splitlines():
            k, _, rest = line.partition(":")
            parts = rest.strip().split()
            if parts:
                mem[k] = int(parts[0])  # KiB
        total_gb = mem.get("MemTotal", 0) / (1024 * 1024)
        avail_gb = mem.get("MemAvailable", 0) / (1024 * 1024)
        used_gb = max(0.0, total_gb - avail_gb)
        pct = (used_gb / total_gb * 100) if total_gb > 0 else 0
        stats["ram"] = f"{used_gb:.1f} / {total_gb:.1f} GiB ({pct:.0f}%)"
    except Exception:
        pass
    # Load average & uptime
    try:
        la1, la5, la15 = os.getloadavg()
        stats["load"] = f"{la1:.2f} {la5:.2f} {la15:.2f} ({os.cpu_count() or 1} threads)"
    except Exception:
        pass
    try:
        up_s = int(float(Path("/proc/uptime").read_text().split()[0]))
        h, rem = divmod(up_s, 3600)
        m = rem // 60
        stats["uptime"] = f"{h}h {m}m"
    except Exception:
        pass
    # Root disk
    try:
        du = shutil.disk_usage("/")
        used_g = du.used / (1024 ** 3)
        tot_g = du.total / (1024 ** 3)
        stats["disk_root"] = f"{used_g:.0f} / {tot_g:.0f} GiB ({du.used / du.total * 100:.0f}%)"
    except Exception:
        pass
    # CPU / package temp
    try:
        temps = []
        for hw in sorted(Path("/sys/class/hwmon").glob("hwmon*")):
            name_f = hw / "name"
            name = name_f.read_text().strip() if name_f.is_file() else ""
            if any(k in name.lower() for k in ("k10temp", "coretemp", "zenpower", "cpu", "amdgpu")):
                for tf in sorted(hw.glob("temp*_input")):
                    val = int(tf.read_text().strip()) / 1000.0
                    if 10.0 < val < 120.0:
                        temps.append(f"{name}: {val:.0f}°C")
                        break
        if temps:
            stats["temps"] = ", ".join(temps[:3])
    except Exception:
        pass
    # Battery if present
    try:
        for bat in sorted(Path("/sys/class/power_supply").glob("BAT*")):
            cap = (bat / "capacity").read_text().strip()
            st = (bat / "status").read_text().strip()
            stats["battery"] = f"{cap}% ({st})"
            break
    except Exception:
        pass
    return stats


def mpris_list_players() -> list[str]:
    try:
        res = subprocess.run(
            ["busctl", "--user", "--list", "--no-legend"],
            capture_output=True, text=True, timeout=2.5,
        )
        players = []
        for line in res.stdout.splitlines():
            name = line.split()[0] if line.split() else ""
            if name.startswith("org.mpris.MediaPlayer2."):
                players.append(name)
        return players
    except Exception:
        return []


def mpris_get_prop(service: str, prop: str) -> str:
    try:
        res = subprocess.run(
            [
                "gdbus", "call", "--session",
                "--dest", service,
                "--object-path", "/org/mpris/MediaPlayer2",
                "--method", "org.freedesktop.DBus.Properties.Get",
                "org.mpris.MediaPlayer2.Player", prop,
            ],
            capture_output=True, text=True, timeout=2.0,
        )
        return res.stdout.strip()
    except Exception:
        return ""


def mpris_pick_player() -> tuple[str | None, str]:
    players = mpris_list_players()
    if not players:
        return None, ""
    fallback = players[0]
    fallback_st = ""
    for p in players:
        st = mpris_get_prop(p, "PlaybackStatus")
        if "Playing" in st:
            return p, "Playing"
        if not fallback_st:
            fallback_st = "Paused" if "Paused" in st else "Stopped"
    return fallback, fallback_st


class AudioPlayer:
    """Streams 24kHz mono s16le PCM to PipeWire via `pw-cat -p` with instant flush."""

    def __init__(self, on_playback_change=None, volume: float = 1.0) -> None:
        self.proc: asyncio.subprocess.Process | None = None
        self.queue: asyncio.Queue[bytes | None] = asyncio.Queue()
        self.task: asyncio.Task[None] | None = None
        self.playing: bool = False
        self.ai_level: float = 0.0
        self.volume: float = max(0.0, min(1.5, float(volume)))
        self._buf = bytearray()
        self._drain_until: float = 0.0
        self._on_playback_change = on_playback_change

    def start(self) -> None:
        self.task = asyncio.create_task(self._loop())

    async def _ensure_proc(self) -> asyncio.subprocess.Process | None:
        if self.proc is not None and self.proc.returncode is None:
            return self.proc
        try:
            self.proc = await asyncio.create_subprocess_exec(
                "pw-cat", "-p", "--raw",
                "--rate", str(OUT_RATE),
                "--channels", "1",
                "--format", "s16",
                "-",
                stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.DEVNULL,
                stderr=asyncio.subprocess.DEVNULL,
            )
            return self.proc
        except Exception:
            self.proc = None
            return None

    async def feed(self, pcm: bytes) -> None:
        if not pcm:
            return
        await self.queue.put(pcm)

    async def flush_interrupt(self) -> None:
        while not self.queue.empty():
            try:
                self.queue.get_nowait()
            except asyncio.QueueEmpty:
                break
        self._buf.clear()
        self.ai_level = 0.0
        self._drain_until = 0.0
        proc = self.proc
        self.proc = None
        if proc is not None and proc.returncode is None:
            with contextlib.suppress(Exception):
                proc.terminate()
            with contextlib.suppress(Exception):
                await asyncio.wait_for(proc.wait(), timeout=0.25)
            if proc.returncode is None:
                with contextlib.suppress(Exception):
                    proc.kill()
        if self.playing:
            self.playing = False
            emit({"type": "playback", "active": False})
            if self._on_playback_change:
                self._on_playback_change(False)

    async def close(self) -> None:
        await self.flush_interrupt()
        if self.task:
            self.task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self.task

    async def _loop(self) -> None:
        while True:
            try:
                timeout = 0.12 if self.playing else 1.0
                chunk = await asyncio.wait_for(self.queue.get(), timeout=timeout)
            except asyncio.TimeoutError:
                now = time.monotonic()
                if self.playing and now >= self._drain_until:
                    if self._buf and self.proc and self.proc.stdin and self.proc.returncode is None:
                        try:
                            self.proc.stdin.write(scale_pcm(bytes(self._buf), self.volume))
                            await self.proc.stdin.drain()
                        except Exception:
                            pass
                        self._buf.clear()
                    self.playing = False
                    self.ai_level = 0.0
                    emit({"type": "playback", "active": False})
                    if self._on_playback_change:
                        self._on_playback_change(False)
                elif self.playing:
                    self.ai_level *= 0.82
                continue

            if chunk is None:
                break

            proc = await self._ensure_proc()
            if proc is None or proc.stdin is None:
                continue

            if not self.playing:
                self.playing = True
                emit({"type": "playback", "active": True})
                if self._on_playback_change:
                    self._on_playback_change(True)

            rms = pcm_rms(chunk)
            vis_scale = 0.0 if self.volume <= 0.001 else min(1.0, max(0.3, self.volume))
            self.ai_level = max(self.ai_level * 0.45, rms * vis_scale)
            self._buf.extend(chunk)
            now = time.monotonic()
            chunk_dur = len(chunk) / OUT_BYTES_PER_SEC
            self._drain_until = max(now, self._drain_until) + chunk_dur + 0.12

            try:
                while len(self._buf) >= PIPE_BLOCK_BYTES:
                    block = bytes(self._buf[:PIPE_BLOCK_BYTES])
                    del self._buf[:PIPE_BLOCK_BYTES]
                    proc.stdin.write(scale_pcm(block, self.volume))
                if self._buf and self.queue.empty():
                    block = bytes(self._buf)
                    self._buf.clear()
                    proc.stdin.write(scale_pcm(block, self.volume))
                await proc.stdin.drain()
            except Exception:
                self.proc = None


class MultiMicCapture:
    """Captures 16kHz mono PCM from non-monitor PipeWire sources and locks onto speech."""

    def __init__(self, on_chunk) -> None:
        self.on_chunk = on_chunk
        self.muted = False
        self.mic_level = 0.0
        self.procs: list[asyncio.subprocess.Process] = []
        self.tasks: list[asyncio.Task[None]] = []
        self.active_src: str | None = None
        self.src_levels: dict[str, float] = {}

    async def start(self) -> None:
        sources = list_mic_sources()
        if not sources:
            sources = [""]
        self.active_src = sources[0]
        for src in sources[:4]:
            cmd = [
                "pw-record", "--raw",
                "--rate", str(MIC_RATE),
                "--channels", "1",
                "--format", "s16",
            ]
            if src:
                cmd += ["--target", src]
            cmd.append("-")
            try:
                p = await asyncio.create_subprocess_exec(
                    *cmd,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.DEVNULL,
                )
                self.procs.append(p)
                self.tasks.append(asyncio.create_task(self._read_source(src, p)))
            except Exception:
                pass

    async def _read_source(self, src: str, proc: asyncio.subprocess.Process) -> None:
        assert proc.stdout is not None
        while True:
            try:
                data = await proc.stdout.readexactly(MIC_CHUNK_BYTES)
            except (asyncio.IncompleteReadError, Exception):
                break
            lvl = 0.0 if self.muted else pcm_rms(data)
            self.src_levels[src] = lvl
            cur_lvl = self.src_levels.get(self.active_src or "", 0.0)
            if lvl > 0.14 and lvl > cur_lvl * 1.6 + 0.05:
                self.active_src = src
            if src == self.active_src:
                self.mic_level = lvl
                if not self.muted:
                    await self.on_chunk(data, lvl)

    async def stop(self) -> None:
        for t in self.tasks:
            t.cancel()
        for t in self.tasks:
            with contextlib.suppress(asyncio.CancelledError):
                await t
        for p in self.procs:
            if p.returncode is None:
                with contextlib.suppress(Exception):
                    p.terminate()
        for p in self.procs:
            if p.returncode is None:
                with contextlib.suppress(Exception):
                    await asyncio.wait_for(p.wait(), timeout=0.25)
                if p.returncode is None:
                    with contextlib.suppress(Exception):
                        p.kill()
        self.procs.clear()
        self.tasks.clear()


class GeminiAssistantDaemon:
    def __init__(self, voice: str, volume: float = 1.0) -> None:
        self.voice = voice or DEFAULT_VOICE
        self.ws: Any = None
        self.player = AudioPlayer(self._on_playback_change, volume=volume)
        self.mic = MultiMicCapture(self._on_mic_chunk)
        self.running = True
        self.state = "connecting"
        self._send_lock = asyncio.Lock()
        self._phase = 0.0
        self._turn_user_started = False
        self._turn_ai_started = False
        self._turn_complete = False
        self._last_mic_speech = 0.0
        self._preview_files: list[Path] = []
        self._action_seq = 0
        self._last_capture: dict[str, Any] | None = None
        self._ydotool_env = ydotool_env()

    def _on_playback_change(self, active: bool) -> None:
        if not active and self._turn_complete and self.state == "speaking":
            self.set_state("listening")

    def set_state(self, s: str) -> None:
        if s != self.state:
            self.state = s
            emit({"type": "state", "state": s})

    async def _ws_send(self, payload: dict[str, Any]) -> None:
        if self.ws is None:
            return
        async with self._send_lock:
            if self.ws is None:
                return
            try:
                await self.ws.send(json.dumps(payload))
            except Exception:
                pass

    async def _on_mic_chunk(self, data: bytes, lvl: float) -> None:
        if self.ws is None or not self.running:
            return
        if lvl > 0.14:
            self._last_mic_speech = time.monotonic()
        b64 = base64.b64encode(data).decode("ascii")
        await self._ws_send({
            "realtimeInput": {
                "audio": {
                    "mimeType": f"audio/pcm;rate={MIC_RATE}",
                    "data": b64,
                }
            }
        })

    async def _levels_loop(self) -> None:
        smooth_mic = 0.0
        smooth_ai = 0.0
        while self.running:
            self._phase += 0.22
            raw_mic = self.mic.mic_level
            raw_ai = self.player.ai_level if self.player.playing else 0.0
            smooth_mic = raw_mic if raw_mic > smooth_mic else smooth_mic * 0.76 + raw_mic * 0.24
            smooth_ai = raw_ai if raw_ai > smooth_ai else smooth_ai * 0.78 + raw_ai * 0.22
            active_l = smooth_ai if self.state == "speaking" else smooth_mic
            if self.state == "thinking":
                active_l = 0.26 + 0.12 * math.sin(self._phase)
            elif self.state == "connecting":
                active_l = 0.18 + 0.08 * math.sin(self._phase * 1.2)
            emit({
                "type": "levels",
                "mic": round(smooth_mic, 3),
                "ai": round(smooth_ai, 3),
                "bars": make_bars(active_l, self._phase, 9),
            })
            await asyncio.sleep(0.033)

    async def _stdin_loop(self) -> None:
        loop = asyncio.get_running_loop()
        reader = asyncio.StreamReader()
        protocol = asyncio.StreamReaderProtocol(reader)
        try:
            await loop.connect_read_pipe(lambda: protocol, sys.stdin)
        except Exception:
            return
        while self.running:
            raw = await reader.readline()
            if not raw:
                self.running = False
                if self.ws:
                    with contextlib.suppress(Exception):
                        await self.ws.close()
                break
            try:
                msg = json.loads(raw.decode("utf-8", errors="replace").strip())
            except Exception:
                continue
            cmd = msg.get("cmd")
            if cmd == "stop":
                self.running = False
                if self.ws:
                    with contextlib.suppress(Exception):
                        await self.ws.close()
                break
            elif cmd == "mute_mic":
                self.mic.muted = bool(msg.get("muted"))
                if self.mic.muted:
                    self.mic.mic_level = 0.0
                    await self._ws_send({"realtimeInput": {"audioStreamEnd": True}})
            elif cmd == "volume":
                try:
                    self.player.volume = max(0.0, min(1.5, float(msg.get("value", 1.0))))
                except Exception:
                    pass
            elif cmd == "interrupt":
                await self.player.flush_interrupt()
                self.set_state("listening")
                emit({"type": "interrupted"})
            elif cmd == "text":
                txt = str(msg.get("text") or "").strip()
                if txt:
                    await self.player.flush_interrupt()
                    emit({"type": "user_text", "text": txt, "append": False})
                    self.set_state("thinking")
                    await self._ws_send({"realtimeInput": {"text": txt}})

    # ---- Tool event helpers -------------------------------------------------

    def _tool_start(self, aid: str, name: str, detail: str, url: str = "") -> None:
        emit({
            "type": "tool_start",
            "id": aid,
            "name": name,
            "label": TOOL_LABELS.get(name, name),
            "detail": detail[:80],
            "url": url,
        })

    def _tool_done(
        self,
        aid: str,
        name: str,
        ok: bool,
        summary: str = "",
        preview: str = "",
        image: str = "",
        url: str = "",
    ) -> None:
        emit({
            "type": "tool_done",
            "id": aid,
            "name": name,
            "ok": ok,
            "summary": summary[:120],
            "preview": trim_preview(preview),
            "image": image,
            "url": url,
        })

    async def _run_subproc(
        self, argv: list[str], timeout: float = 10.0, env: dict[str, str] | None = None
    ) -> tuple[int, str, str]:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=env,
        )
        try:
            out_b, err_b = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        except asyncio.TimeoutError:
            with contextlib.suppress(Exception):
                proc.kill()
            return -1, "", f"timeout após {int(timeout)}s"
        return (
            proc.returncode if proc.returncode is not None else -1,
            out_b.decode("utf-8", errors="replace").strip(),
            err_b.decode("utf-8", errors="replace").strip(),
        )

    async def _hypr_dispatch(self, lua_expr: str) -> tuple[bool, str]:
        """Executes a Hyprland Lua dispatcher (`hl.dsp.*`) and verifies rc == 0."""
        rc, out, err = await self._run_subproc(["hyprctl", "dispatch", lua_expr], timeout=3.0)
        if rc != 0:
            return False, (err or out or f"hyprctl exit {rc}")
        return True, out

    async def _move_cursor_abs(self, x: int, y: int) -> tuple[bool, str]:
        return await self._hypr_dispatch(f"hl.dsp.cursor.move({{ x = {int(x)}, y = {int(y)} }})")

    async def _ui_duck(self, active: bool) -> None:
        """Tells Quickshell to drop Catcher & duck HUD click-through during screen capture / UI injection."""
        emit({"type": "ui_control", "active": active})
        if active:
            await asyncio.sleep(0.11)

    async def _smooth_move_cursor(
        self,
        target_x: int,
        target_y: int,
        mon: str,
        target_lx: int,
        target_ly: int,
        label: str = "",
    ) -> tuple[bool, str]:
        """Glides the Hyprland cursor smoothly along an eased curve with a synchronized overlay trail."""
        cur = get_cursor_pos()
        if cur is None:
            return await self._move_cursor_abs(target_x, target_y)
        sx, sy = cur
        dist = math.hypot(target_x - sx, target_y - sy)
        if dist < 10:
            return await self._move_cursor_abs(target_x, target_y)

        dur_ms = int(max(160, min(340, 120 + dist * 0.16)))
        steps = max(12, min(24, dur_ms // 14))
        _, start_lx, start_ly = abs_to_monitor_local(sx, sy, preferred_mon=mon)
        emit({
            "type": "pointer_fx",
            "kind": "glide",
            "monitor": mon,
            "x": start_lx,
            "y": start_ly,
            "x2": target_lx,
            "y2": target_ly,
            "duration": dur_ms,
            "label": label,
        })

        t0 = time.monotonic()
        step_sec = (dur_ms / 1000.0) / steps
        last_ok, last_msg = True, ""
        for i in range(1, steps + 1):
            if not self.running:
                break
            e = ease_in_out_cubic(i / steps)
            ix = int(round(sx + (target_x - sx) * e))
            iy = int(round(sy + (target_y - sy) * e))
            last_ok, last_msg = await self._move_cursor_abs(ix, iy)
            if not last_ok:
                return False, last_msg
            wait = (t0 + step_sec * i) - time.monotonic()
            if wait > 0.002:
                await asyncio.sleep(wait)
        # Guarantee exact landing pixel
        return await self._move_cursor_abs(target_x, target_y)

    async def _capture_and_stream(
        self,
        target: str = "monitor",
        monitor: str = "",
        make_thumb: bool = True,
        duck_hud: bool = True,
    ) -> tuple[bool, str, str, dict[str, Any]]:
        """Captures monitor or active window, remembers logical capture box, streams JPEG to Gemini."""
        if duck_hud:
            await self._ui_duck(True)
        try:
            fd, tmp_name = tempfile.mkstemp(prefix="qs-assist-", suffix=".png")
            os.close(fd)
            tmp_png = Path(tmp_name)

            boxes = get_monitor_boxes()
            chosen_mon = next((b for b in boxes if b["name"] == monitor), None) if monitor else None
            if chosen_mon is None:
                chosen_mon = focused_monitor_box()

            cap_box = {
                "target": target,
                "monitor": chosen_mon["name"],
                "x": chosen_mon["x"],
                "y": chosen_mon["y"],
                "w": chosen_mon["w"],
                "h": chosen_mon["h"],
            }
            detail = chosen_mon["name"] or "tela"
            cmd = ["grim"]

            if target == "active_window":
                rc, out, _ = await self._run_subproc(["hyprctl", "-j", "activewindow"], timeout=3.0)
                if rc == 0 and out:
                    win = json.loads(out)
                    at = win.get("at")
                    sz = win.get("size")
                    if at and sz and sz[0] > 0 and sz[1] > 0:
                        cmd += ["-g", f"{at[0]},{at[1]} {sz[0]}x{sz[1]}"]
                        detail = str(win.get("class") or win.get("title") or "janela ativa")
                        cap_box = {
                            "target": "active_window",
                            "monitor": chosen_mon["name"],
                            "x": int(at[0]),
                            "y": int(at[1]),
                            "w": int(sz[0]),
                            "h": int(sz[1]),
                        }
                    elif chosen_mon["name"]:
                        cmd += ["-o", chosen_mon["name"]]
            elif chosen_mon["name"]:
                cmd += ["-o", chosen_mon["name"]]

            cmd.append(str(tmp_png))
            rc, _, err = await self._run_subproc(cmd, timeout=5.0)
            if rc != 0 or not tmp_png.is_file():
                with contextlib.suppress(Exception):
                    tmp_png.unlink()
                return False, err or "grim falhou", "", cap_box

            img_url = ""
            try:
                if Image is not None:
                    im = Image.open(tmp_png).convert("RGB")
                    im_model = im.copy()
                    im_model.thumbnail((1280, 1280))
                    # Draw subtle 0..1000 coordinate ruler grid + cursor marker for accurate targeting
                    im_model = annotate_coord_grid(im_model, cap_box)
                    buf = io.BytesIO()
                    im_model.save(buf, format="JPEG", quality=85)
                    jpeg_bytes = buf.getvalue()
                    mime = "image/jpeg"
                    if make_thumb:
                        RUNTIME_PREVIEW_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
                        preview_path = RUNTIME_PREVIEW_DIR / f"shot-{os.getpid()}-{self._action_seq}.jpg"
                        im_thumb = im.copy()
                        im_thumb.thumbnail((640, 360))
                        im_thumb.save(preview_path, format="JPEG", quality=84)
                        os.chmod(preview_path, 0o600)
                        self._preview_files.append(preview_path)
                        img_url = preview_path.as_uri()
                else:
                    jpeg_bytes = tmp_png.read_bytes()
                    mime = "image/png"
                    if make_thumb:
                        RUNTIME_PREVIEW_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
                        preview_path = RUNTIME_PREVIEW_DIR / f"shot-{os.getpid()}-{self._action_seq}.png"
                        preview_path.write_bytes(jpeg_bytes)
                        os.chmod(preview_path, 0o600)
                        self._preview_files.append(preview_path)
                        img_url = preview_path.as_uri()
            finally:
                with contextlib.suppress(Exception):
                    tmp_png.unlink()

            self._last_capture = cap_box
            b64 = base64.b64encode(jpeg_bytes).decode("ascii")
            await self._ws_send({
                "realtimeInput": {
                    "video": {"mimeType": mime, "data": b64}
                }
            })
            await asyncio.sleep(0.05)
            return True, detail, img_url, cap_box
        finally:
            if duck_hud:
                await self._ui_duck(False)

    async def _post_ui_refresh(self, screenshot_after: Any) -> bool:
        if screenshot_after is False:
            return False
        await asyncio.sleep(0.24)
        cap = self._last_capture
        target = str(cap.get("target") or "monitor") if cap else "monitor"
        mon = str(cap.get("monitor") or "") if cap else ""
        ok, _, _, _ = await self._capture_and_stream(target=target, monitor=mon, make_thumb=False, duck_hud=False)
        return ok

    # ---- Full PC tool execution (direct, no confirmation) -------------------

    async def _exec_tool(self, aid: str, name: str, args: dict[str, Any]) -> dict[str, Any]:
        # 1. run_shell
        if name == "run_shell":
            command = str(args.get("command") or "").strip()
            if not command:
                return {"ok": False, "error": "empty command"}
            self._tool_start(aid, name, command)
            try:
                rc, stdout, stderr = await self._run_subproc(["bash", "-c", command], timeout=20.0)
                ok = rc == 0
                prev = stdout or stderr
                self._tool_done(aid, name, ok, summary=f"exit {rc}" if not ok else "", preview=prev)
                return {
                    "ok": ok,
                    "exit_code": rc,
                    "stdout": stdout[:4000],
                    "stderr": stderr[:1500],
                }
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 2. files
        if name == "files":
            action = str(args.get("action") or "read").strip().lower()
            raw_path = str(args.get("path") or "").strip()
            if not raw_path:
                return {"ok": False, "error": "missing path"}
            p = Path(os.path.expanduser(raw_path)).resolve()
            self._tool_start(aid, name, f"{action}: {raw_path}")
            try:
                if action == "read":
                    txt = p.read_text(encoding="utf-8", errors="replace")
                    self._tool_done(aid, name, True, summary=f"{len(txt)} chars", preview=txt)
                    return {"ok": True, "path": str(p), "content": txt[:6000]}
                elif action in ("write", "append"):
                    content = str(args.get("content") or "")
                    p.parent.mkdir(parents=True, exist_ok=True)
                    mode = "a" if action == "append" else "w"
                    with p.open(mode, encoding="utf-8") as f:
                        f.write(content)
                    self._tool_done(aid, name, True, summary=f"salvo ({len(content)} chars)", preview=content)
                    return {"ok": True, "path": str(p), "chars": len(content)}
                elif action == "list":
                    entries = sorted(e.name + ("/" if e.is_dir() else "") for e in p.iterdir())
                    listing = "\n".join(entries[:60])
                    self._tool_done(aid, name, True, summary=f"{len(entries)} itens", preview=listing)
                    return {"ok": True, "path": str(p), "entries": entries[:120]}
                self._tool_done(aid, name, False, summary=f"ação desconhecida: {action}")
                return {"ok": False, "error": f"unknown action: {action}"}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 3. open_url
        if name == "open_url":
            url = str(args.get("url") or "").strip()
            if not re.match(r"^https?://", url):
                return {"ok": False, "error": "URL must start with http:// or https://"}
            self._tool_start(aid, name, url, url=url)
            try:
                subprocess.Popen(
                    ["xdg-open", url],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                self._tool_done(aid, name, True, summary="Aberto no navegador", url=url)
                return {"ok": True, "opened": url}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 4. launch_app
        if name == "launch_app":
            command = str(args.get("command") or "").strip()
            if not command:
                return {"ok": False, "error": "empty command"}
            self._tool_start(aid, name, command)
            try:
                subprocess.Popen(
                    ["setsid", "-f", "bash", "-c", command],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                self._tool_done(aid, name, True, summary=f"Iniciado: {command}")
                return {"ok": True, "launched": command}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 5. capture_screen (monitor OR active_window + thumbnail for HUD)
        if name == "capture_screen":
            target = str(args.get("target") or "monitor").strip().lower()
            mon = str(args.get("monitor") or "").strip()
            self._tool_start(aid, name, "janela ativa" if target == "active_window" else (mon or "tela"))
            try:
                ok, detail, img_url, cap_box = await self._capture_and_stream(
                    target=target, monitor=mon, make_thumb=True, duck_hud=True
                )
                if not ok:
                    self._tool_done(aid, name, False, summary=detail)
                    return {"ok": False, "error": detail}
                # Futuristic scanline sweep AFTER grim finishes (keeps screenshot clean)
                emit({
                    "type": "pointer_fx",
                    "kind": "scan",
                    "monitor": cap_box["monitor"],
                    "label": f"Lendo tela ({detail})",
                })
                self._tool_done(aid, name, True, summary=f"Capturado ({detail})", image=img_url)
                return {
                    "ok": True,
                    "target": detail,
                    "monitor": cap_box["monitor"],
                    "logical_size": f"{cap_box['w']}x{cap_box['h']}",
                    "coordinate_system": "normalized 0..1000 grid drawn on image (100-unit ruler lines + red cursor marker)",
                    "desktop": get_desktop_context(),
                    "note": "Screenshot with 0..1000 coordinate grid sent in video stream.",
                }
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 6. control_audio
        if name == "control_audio":
            action = str(args.get("action") or "get").strip().lower()
            val = args.get("value")
            sink = str(args.get("sink") or "").strip()
            detail = f"{action} {int(round(float(val)))}%" if val is not None else (f"{action} {sink}" if sink else action)
            self._tool_start(aid, name, detail)
            try:
                if action == "set_volume" and val is not None:
                    pct = max(0, min(150, int(round(float(val)))))
                    await self._run_subproc(["wpctl", "set-volume", "-l", "1.5", "@DEFAULT_AUDIO_SINK@", f"{pct}%"], 3)
                elif action == "adjust_volume" and val is not None:
                    delta = int(round(float(val)))
                    arg = f"{abs(delta)}%+" if delta >= 0 else f"{abs(delta)}%-"
                    await self._run_subproc(["wpctl", "set-volume", "-l", "1.5", "@DEFAULT_AUDIO_SINK@", arg], 3)
                elif action == "mute":
                    await self._run_subproc(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1"], 3)
                elif action == "unmute":
                    await self._run_subproc(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"], 3)
                elif action == "toggle_mute":
                    await self._run_subproc(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], 3)
                elif action == "mic_mute":
                    await self._run_subproc(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "1"], 3)
                elif action == "mic_unmute":
                    await self._run_subproc(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "0"], 3)
                elif action == "mic_toggle_mute":
                    await self._run_subproc(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], 3)
                elif action == "list_sinks":
                    _, out, _ = await self._run_subproc(["pactl", "list", "short", "sinks"], 3)
                    self._tool_done(aid, name, True, summary="Saídas listadas", preview=out)
                    return {"ok": True, "sinks": out}
                elif action == "set_sink" and sink:
                    _, out, _ = await self._run_subproc(["pactl", "list", "short", "sinks"], 3)
                    matched = None
                    for line in out.splitlines():
                        parts = line.split("\t")
                        if len(parts) >= 2 and (sink.lower() in line.lower()):
                            matched = parts[1]
                            break
                    if not matched:
                        self._tool_done(aid, name, False, summary=f"Saída não encontrada: {sink}")
                        return {"ok": False, "error": f"sink not found: {sink}", "available": out}
                    await self._run_subproc(["pactl", "set-default-sink", matched], 3)
                    self._tool_done(aid, name, True, summary=f"Saída: {matched}")
                    return {"ok": True, "sink": matched}

                _, out, _ = await self._run_subproc(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], 3)
                self._tool_done(aid, name, True, summary=out)
                return {"ok": True, "status": out}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 7. control_media (native MPRIS via busctl/gdbus)
        if name == "control_media":
            action = str(args.get("action") or "status").strip().lower()
            self._tool_start(aid, name, action)
            try:
                player, status = mpris_pick_player()
                if not player:
                    self._tool_done(aid, name, False, summary="Nenhum player ativo")
                    return {"ok": False, "error": "no active MPRIS media player"}
                short_name = player.replace("org.mpris.MediaPlayer2.", "").split(".")[0]
                method_map = {
                    "play_pause": "PlayPause",
                    "play": "Play",
                    "pause": "Pause",
                    "next": "Next",
                    "previous": "Previous",
                    "stop": "Stop",
                }
                if action in method_map:
                    rc, _, err = await self._run_subproc([
                        "gdbus", "call", "--session",
                        "--dest", player,
                        "--object-path", "/org/mpris/MediaPlayer2",
                        "--method", f"org.mpris.MediaPlayer2.Player.{method_map[action]}",
                    ], 3)
                    ok = rc == 0
                    self._tool_done(aid, name, ok, summary=f"{short_name}: {action}" if ok else err)
                    return {"ok": ok, "player": short_name, "action": action, "error": err if not ok else ""}
                meta = mpris_get_prop(player, "Metadata")
                title_m = re.search(r"'xesam:title':\s*<'([^']+)'>", meta)
                artist_m = re.search(r"'xesam:artist':\s*<\['([^']+)'", meta)
                title = title_m.group(1) if title_m else ""
                artist = artist_m.group(1) if artist_m else ""
                info = f"{short_name} ({status})" + (f" — {artist} - {title}" if title else "")
                self._tool_done(aid, name, True, summary=info)
                return {"ok": True, "player": short_name, "status": status, "title": title, "artist": artist}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 8. clipboard (read / write / cliphist history)
        if name == "clipboard":
            action = str(args.get("action") or "read").strip().lower()
            query = str(args.get("query") or "").strip().lower()
            self._tool_start(aid, name, f"{action}" + (f": {query}" if query else ""))
            try:
                if action == "write":
                    txt = str(args.get("text") or "")
                    await self._run_subproc(["wl-copy", "--", txt], 3)
                    self._tool_done(aid, name, True, summary=f"Copiado ({len(txt)} chars)", preview=txt)
                    return {"ok": True, "chars": len(txt)}
                if action == "history":
                    _, out, _ = await self._run_subproc(["cliphist", "list"], 4)
                    items = []
                    for line in out.splitlines():
                        _, _, val = line.partition("\t")
                        if not val:
                            continue
                        if query and query not in val.lower():
                            continue
                        items.append(val)
                        if len(items) >= 15:
                            break
                    prev = "\n".join(items[:6])
                    self._tool_done(aid, name, True, summary=f"{len(items)} itens", preview=prev)
                    return {"ok": True, "items": items}
                _, out, _ = await self._run_subproc(["wl-paste", "--no-newline"], 3)
                self._tool_done(aid, name, True, summary=f"{len(out)} chars", preview=out)
                return {"ok": True, "text": out[:4000]}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 9. control_hyprland (Hyprland Lua hl.dsp.* dispatchers + live desktop sync)
        if name == "control_hyprland":
            action = str(args.get("action") or "active_window").strip().lower()
            ws = args.get("workspace")
            query = str(args.get("query") or "").strip()
            detail = f"{action} {ws}" if ws is not None else (f"{action} {query}" if query else action)
            self._tool_start(aid, name, detail)
            try:
                if action == "focus_workspace" and ws is not None:
                    w = max(1, min(20, int(ws)))
                    ok, msg = await self._hypr_dispatch(f"hl.dsp.focus({{ workspace = {w} }})")
                    if not ok:
                        self._tool_done(aid, name, False, summary=msg)
                        return {"ok": False, "error": msg}
                    await asyncio.sleep(0.18)
                    ctx = get_desktop_context()
                    # Refresh model's view of the newly focused workspace automatically
                    await self._capture_and_stream(target="monitor", monitor=str(ctx.get("focused_monitor") or ""), make_thumb=False, duck_hud=True)
                    self._tool_done(aid, name, True, summary=f"Workspace {w}")
                    return {"ok": True, "workspace": w, "desktop": ctx, "screen_refreshed": True}
                if action == "move_to_workspace" and ws is not None:
                    w = max(1, min(20, int(ws)))
                    ok, msg = await self._hypr_dispatch(f"hl.dsp.window.move({{ workspace = {w} }})")
                    if not ok:
                        self._tool_done(aid, name, False, summary=msg)
                        return {"ok": False, "error": msg}
                    await asyncio.sleep(0.16)
                    self._tool_done(aid, name, True, summary=f"Movido p/ workspace {w}")
                    return {"ok": True, "workspace": w, "desktop": get_desktop_context()}
                if action == "focus_window" and query:
                    _, out, _ = await self._run_subproc(["hyprctl", "-j", "clients"], 3)
                    clients = json.loads(out) if out else []
                    q = query.lower()
                    hit = next(
                        (c for c in clients if q in str(c.get("class", "")).lower() or q in str(c.get("title", "")).lower()),
                        None,
                    )
                    if not hit:
                        self._tool_done(aid, name, False, summary=f"Janela não encontrada: {query}")
                        return {"ok": False, "error": f"window not found: {query}", "desktop": get_desktop_context()}
                    addr = str(hit.get("address") or "")
                    if not re.match(r"^0x[0-9a-fA-F]+$", addr):
                        self._tool_done(aid, name, False, summary="Endereço de janela inválido")
                        return {"ok": False, "error": "invalid window address"}
                    ok, msg = await self._hypr_dispatch(f'hl.dsp.focus({{ window = hl.get_window("address:{addr}") }})')
                    if not ok:
                        self._tool_done(aid, name, False, summary=msg)
                        return {"ok": False, "error": msg}
                    await asyncio.sleep(0.18)
                    ctx = get_desktop_context()
                    await self._capture_and_stream(target="monitor", monitor=str(ctx.get("focused_monitor") or ""), make_thumb=False, duck_hud=True)
                    lbl = f"{hit.get('class', '')} — {hit.get('title', '')}"[:60]
                    self._tool_done(aid, name, True, summary=lbl)
                    return {"ok": True, "focused": lbl, "desktop": ctx, "screen_refreshed": True}
                if action == "close_window":
                    ok, msg = await self._hypr_dispatch("hl.dsp.window.close()")
                    self._tool_done(aid, name, ok, summary="Janela ativa fechada" if ok else msg)
                    return {"ok": ok, "error": "" if ok else msg, "desktop": get_desktop_context()}
                if action == "toggle_floating":
                    ok, msg = await self._hypr_dispatch('hl.dsp.window.float({ action = "toggle" })')
                    self._tool_done(aid, name, ok, summary="Floating alternado" if ok else msg)
                    return {"ok": ok, "error": "" if ok else msg}
                if action == "fullscreen":
                    ok, msg = await self._hypr_dispatch('hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })')
                    self._tool_done(aid, name, ok, summary="Fullscreen alternado" if ok else msg)
                    return {"ok": ok, "error": "" if ok else msg}
                if action == "windows":
                    ctx = get_desktop_context()
                    wins = ctx.get("open_windows") or []
                    self._tool_done(aid, name, True, summary=f"{len(wins)} janelas", preview="\n".join(wins))
                    return {"ok": True, "desktop": ctx}

                ctx = get_desktop_context()
                self._tool_done(aid, name, True, summary=f"ws {ctx.get('active_workspace', '?')} · {ctx.get('focused_monitor', '')}")
                return {"ok": True, "desktop": ctx}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 10. control_system
        if name == "control_system":
            action = str(args.get("action") or "stats").strip().lower()
            val = str(args.get("value") or "").strip()
            self._tool_start(aid, name, f"{action}" + (f" {val}" if val else ""))
            try:
                if action == "stats":
                    st = collect_system_stats()
                    lines = [f"{k}: {v}" for k, v in st.items()]
                    self._tool_done(aid, name, True, summary=st.get("ram", "OK"), preview="\n".join(lines))
                    return {"ok": True, **st}
                if action == "brightness_get":
                    _, out, _ = await self._run_subproc(["brightnessctl", "-m"], 3)
                    self._tool_done(aid, name, True, summary=out)
                    return {"ok": True, "brightness": out}
                if action in ("brightness_set", "brightness_adjust") and val:
                    arg = val
                    if action == "brightness_set" and not arg.endswith("%"):
                        arg = f"{arg}%"
                    elif action == "brightness_adjust":
                        n = int(round(float(val.replace("%", ""))))
                        arg = f"+{abs(n)}%" if n >= 0 else f"{abs(n)}%-"
                    rc, out, err = await self._run_subproc(["brightnessctl", "set", arg], 3)
                    self._tool_done(aid, name, rc == 0, summary=out.splitlines()[-1] if out else (err or arg))
                    return {"ok": rc == 0, "output": out, "error": err}
                if action == "notify":
                    title = str(args.get("title") or "Assistente")
                    body = str(args.get("body") or val or "")
                    await self._run_subproc(["notify-send", "-a", "Gemini Live", "--", title, body], 3)
                    self._tool_done(aid, name, True, summary=title)
                    return {"ok": True}
                if action == "open_settings":
                    tab = val or "audio"
                    await self._run_subproc(["qs", "ipc", "call", "settings", "open", tab], 3)
                    self._tool_done(aid, name, True, summary=f"Control Center ({tab})")
                    return {"ok": True, "tab": tab}
                if action == "toggle_github":
                    await self._run_subproc(["qs", "ipc", "call", "github", "toggle"], 3)
                    self._tool_done(aid, name, True, summary="Painel GitHub")
                    return {"ok": True}
                if action == "toggle_notifs":
                    await self._run_subproc(["qs", "ipc", "call", "notifs", "toggle"], 3)
                    self._tool_done(aid, name, True, summary="Calendário & Notificações")
                    return {"ok": True}
                if action == "toggle_clipboard":
                    await self._run_subproc(["qs", "ipc", "call", "clipboard", "toggle"], 3)
                    self._tool_done(aid, name, True, summary="Histórico do Clipboard")
                    return {"ok": True}
                if action == "lock":
                    subprocess.Popen(["setsid", "-f", "hyprlock"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    self._tool_done(aid, name, True, summary="Tela bloqueada")
                    return {"ok": True}
                if action == "suspend":
                    subprocess.Popen(["systemctl", "suspend"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    self._tool_done(aid, name, True, summary="Suspendendo…")
                    return {"ok": True}
                self._tool_done(aid, name, False, summary=f"ação desconhecida: {action}")
                return {"ok": False, "error": f"unknown action: {action}"}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 11. control_network (Wi-Fi / Bluetooth / Proton VPN)
        if name == "control_network":
            action = str(args.get("action") or "wifi_status").strip().lower()
            target = str(args.get("target") or "").strip()
            self._tool_start(aid, name, f"{action}" + (f": {target}" if target else ""))
            try:
                if action == "wifi_status":
                    _, out, _ = await self._run_subproc(["nmcli", "-t", "-f", "ACTIVE,SSID,SIGNAL", "dev", "wifi"], 6)
                    active = [l for l in out.splitlines() if l.startswith("yes:")]
                    summary = active[0] if active else "Desconectado"
                    self._tool_done(aid, name, True, summary=summary, preview="\n".join(active))
                    return {"ok": True, "active": active}
                if action == "wifi_list":
                    _, out, _ = await self._run_subproc(["nmcli", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list"], 8)
                    self._tool_done(aid, name, True, summary="Redes Wi-Fi", preview=out)
                    return {"ok": True, "networks": out[:3000]}
                if action == "wifi_on":
                    rc, _, err = await self._run_subproc(["nmcli", "radio", "wifi", "on"], 5)
                    self._tool_done(aid, name, rc == 0, summary="Wi-Fi ligado" if rc == 0 else err)
                    return {"ok": rc == 0, "error": err}
                if action == "wifi_off":
                    rc, _, err = await self._run_subproc(["nmcli", "radio", "wifi", "off"], 5)
                    self._tool_done(aid, name, rc == 0, summary="Wi-Fi desligado" if rc == 0 else err)
                    return {"ok": rc == 0, "error": err}
                if action == "wifi_connect" and target:
                    rc, out, err = await self._run_subproc(["nmcli", "connection", "up", "id", target], 15)
                    self._tool_done(aid, name, rc == 0, summary=out or err)
                    return {"ok": rc == 0, "output": out, "error": err}
                if action == "bt_status":
                    _, out, _ = await self._run_subproc(["bluetoothctl", "devices", "Connected"], 5)
                    self._tool_done(aid, name, True, summary=out.splitlines()[0] if out else "Nenhum conectado", preview=out)
                    return {"ok": True, "connected": out}
                if action in ("bt_connect", "bt_disconnect") and target:
                    _, devs, _ = await self._run_subproc(["bluetoothctl", "devices"], 5)
                    mac = target if re.match(r"^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$", target) else ""
                    if not mac:
                        for line in devs.splitlines():
                            if target.lower() in line.lower():
                                m = re.search(r"([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}", line)
                                if m:
                                    mac = m.group(0)
                                    break
                    if not mac:
                        self._tool_done(aid, name, False, summary=f"Dispositivo não encontrado: {target}")
                        return {"ok": False, "error": f"device not found: {target}", "devices": devs}
                    sub = "connect" if action == "bt_connect" else "disconnect"
                    rc, out, err = await self._run_subproc(["bluetoothctl", sub, mac], 12)
                    self._tool_done(aid, name, rc == 0, summary=f"{sub} {target}" if rc == 0 else (err or out))
                    return {"ok": rc == 0, "mac": mac, "output": out, "error": err}
                if action == "vpn_status":
                    _, out, err = await self._run_subproc(["protonvpn", "status"], 6)
                    self._tool_done(aid, name, True, summary=(out or err).splitlines()[0] if (out or err) else "OK", preview=out or err)
                    return {"ok": True, "status": out or err}
                if action == "vpn_connect":
                    cmd = ["protonvpn", "connect"] + ([target] if target else [])
                    rc, out, err = await self._run_subproc(cmd, 20)
                    self._tool_done(aid, name, rc == 0, summary=out.splitlines()[-1] if out else err, preview=out or err)
                    return {"ok": rc == 0, "output": out, "error": err}
                if action == "vpn_disconnect":
                    rc, out, err = await self._run_subproc(["protonvpn", "disconnect"], 12)
                    self._tool_done(aid, name, rc == 0, summary=out or err or "VPN desconectada")
                    return {"ok": rc == 0, "output": out, "error": err}
                self._tool_done(aid, name, False, summary=f"ação desconhecida: {action}")
                return {"ok": False, "error": f"unknown action: {action}"}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 12. set_timer (detached so it persists even if the HUD closes)
        if name == "set_timer":
            secs = max(1, min(86400, int(args.get("seconds") or 60)))
            label = str(args.get("label") or "Tempo esgotado!").strip()
            mins, rem = divmod(secs, 60)
            dur_str = f"{mins}m {rem}s" if mins and rem else (f"{mins}m" if mins else f"{rem}s")
            self._tool_start(aid, name, f"{dur_str} — {label}")
            try:
                script = f"sleep {secs} && notify-send -u critical -a 'Gemini Live' -- 'Timer ({dur_str})' {shlex.quote(label)}"
                subprocess.Popen(
                    ["setsid", "-f", "bash", "-c", script],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                self._tool_done(aid, name, True, summary=f"Agendado para {dur_str}")
                return {"ok": True, "seconds": secs, "label": label}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}

        # 13. ui_click (smooth eased glide + Hyprland movecursor + ydotool click + impact ripple FX)
        if name == "ui_click":
            nx = float(args.get("x") or 0)
            ny = float(args.get("y") or 0)
            btn = str(args.get("button") or "left").strip().lower()
            clicks = max(1, min(3, int(args.get("clicks") or 1)))
            btn_code = {"left": "0xC0", "right": "0xC1", "middle": "0xC2"}.get(btn, "0xC0")
            lbl = "Duplo clique" if clicks == 2 else ("Triplo clique" if clicks == 3 else ("Botão direito" if btn == "right" else ("Botão meio" if btn == "middle" else "Clique")))
            abs_x, abs_y, mon, lx, ly = resolve_abs_point(nx, ny, self._last_capture)
            self._tool_start(aid, name, f"{lbl} ({abs_x}, {abs_y})")
            await self._ui_duck(True)
            try:
                mv_ok, mv_err = await self._smooth_move_cursor(abs_x, abs_y, mon, lx, ly)
                if not mv_ok:
                    self._tool_done(aid, name, False, summary=mv_err)
                    return {"ok": False, "error": mv_err}
                await asyncio.sleep(0.03)
                emit({
                    "type": "pointer_fx",
                    "monitor": mon,
                    "x": lx,
                    "y": ly,
                    "kind": "double_click" if clicks >= 2 else ("right_click" if btn == "right" else "click"),
                    "label": lbl,
                })
                cmd = ["ydotool", "click"]
                if clicks > 1:
                    cmd += ["-r", str(clicks), "-D", "35"]
                cmd.append(btn_code)
                rc, _, err = await self._run_subproc(cmd, 4, env=self._ydotool_env)
                if rc != 0:
                    self._tool_done(aid, name, False, summary=err or "ydotool falhou")
                    return {"ok": False, "error": err or "ydotool click failed"}
                refreshed = await self._post_ui_refresh(args.get("screenshot_after", True))
                self._tool_done(aid, name, True, summary=f"{mon} ({abs_x}, {abs_y})")
                return {
                    "ok": True,
                    "abs_x": abs_x,
                    "abs_y": abs_y,
                    "monitor": mon,
                    "screen_refreshed": refreshed,
                    "desktop": get_desktop_context(),
                }
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}
            finally:
                await self._ui_duck(False)

        # 14. ui_move (smooth eased hover cursor at normalized 0..1000)
        if name == "ui_move":
            nx = float(args.get("x") or 0)
            ny = float(args.get("y") or 0)
            abs_x, abs_y, mon, lx, ly = resolve_abs_point(nx, ny, self._last_capture)
            self._tool_start(aid, name, f"({abs_x}, {abs_y})")
            await self._ui_duck(True)
            try:
                mv_ok, mv_err = await self._smooth_move_cursor(abs_x, abs_y, mon, lx, ly, label="Mover")
                if not mv_ok:
                    self._tool_done(aid, name, False, summary=mv_err)
                    return {"ok": False, "error": mv_err}
                emit({"type": "pointer_fx", "monitor": mon, "x": lx, "y": ly, "kind": "move", "label": "Hover"})
                self._tool_done(aid, name, True, summary=f"{mon} ({abs_x}, {abs_y})")
                return {"ok": True, "abs_x": abs_x, "abs_y": abs_y, "monitor": mon}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}
            finally:
                await self._ui_duck(False)

        # 15. ui_drag (smooth glide to start -> eased interpolated drag with tether FX)
        if name == "ui_drag":
            x1, y1, mon, lx1, ly1 = resolve_abs_point(float(args.get("x1") or 0), float(args.get("y1") or 0), self._last_capture)
            x2, y2, _, lx2, ly2 = resolve_abs_point(float(args.get("x2") or 0), float(args.get("y2") or 0), self._last_capture)
            self._tool_start(aid, name, f"({x1},{y1}) → ({x2},{y2})")
            await self._ui_duck(True)
            try:
                mv_ok, mv_err = await self._smooth_move_cursor(x1, y1, mon, lx1, ly1)
                if not mv_ok:
                    self._tool_done(aid, name, False, summary=mv_err)
                    return {"ok": False, "error": mv_err}
                await asyncio.sleep(0.03)
                drag_dist = math.hypot(x2 - x1, y2 - y1)
                drag_ms = int(max(220, min(460, 180 + drag_dist * 0.22)))
                steps = max(14, min(28, drag_ms // 15))
                emit({
                    "type": "pointer_fx",
                    "monitor": mon,
                    "x": lx1, "y": ly1,
                    "x2": lx2, "y2": ly2,
                    "duration": drag_ms,
                    "kind": "drag",
                    "label": "Arrastar",
                })
                await self._run_subproc(["ydotool", "click", "0x40"], 3, env=self._ydotool_env)
                t0 = time.monotonic()
                step_sec = (drag_ms / 1000.0) / steps
                for i in range(1, steps + 1):
                    if not self.running:
                        break
                    e = ease_in_out_cubic(i / steps)
                    ix = int(round(x1 + (x2 - x1) * e))
                    iy = int(round(y1 + (y2 - y1) * e))
                    await self._move_cursor_abs(ix, iy)
                    wait = (t0 + step_sec * i) - time.monotonic()
                    if wait > 0.002:
                        await asyncio.sleep(wait)
                await self._move_cursor_abs(x2, y2)
                await self._run_subproc(["ydotool", "click", "0x80"], 3, env=self._ydotool_env)
                refreshed = await self._post_ui_refresh(args.get("screenshot_after", True))
                self._tool_done(aid, name, True, summary=f"({x1},{y1}) → ({x2},{y2})")
                return {"ok": True, "from": [x1, y1], "to": [x2, y2], "screen_refreshed": refreshed}
            except Exception as e:
                with contextlib.suppress(Exception):
                    await self._run_subproc(["ydotool", "click", "0x80"], 2, env=self._ydotool_env)
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}
            finally:
                await self._ui_duck(False)

        # 16. ui_scroll (smooth glide + animated directional chevrons FX)
        if name == "ui_scroll":
            direction = str(args.get("direction") or "down").strip().lower()
            amount = max(1, min(20, int(args.get("amount") or 5)))
            arrow = {"up": "↑", "down": "↓", "left": "←", "right": "→"}.get(direction, "↓")
            self._tool_start(aid, name, f"{direction} ({amount})")
            await self._ui_duck(True)
            try:
                if args.get("x") is not None and args.get("y") is not None:
                    abs_x, abs_y, mon, lx, ly = resolve_abs_point(float(args["x"]), float(args["y"]), self._last_capture)
                    await self._smooth_move_cursor(abs_x, abs_y, mon, lx, ly)
                    await asyncio.sleep(0.02)
                else:
                    cur = get_cursor_pos()
                    if cur:
                        mon, lx, ly = abs_to_monitor_local(cur[0], cur[1])
                    else:
                        fb = focused_monitor_box()
                        mon, lx, ly = fb["name"], fb["w"] // 2, fb["h"] // 2
                emit({
                    "type": "pointer_fx",
                    "monitor": mon,
                    "x": lx, "y": ly,
                    "direction": direction,
                    "kind": "scroll",
                    "label": f"Scroll {arrow}",
                })
                dx, dy = 0, 0
                if direction == "up":
                    dy = amount
                elif direction == "down":
                    dy = -amount
                elif direction == "right":
                    dx = amount
                elif direction == "left":
                    dx = -amount
                rc, _, err = await self._run_subproc(
                    ["ydotool", "mousemove", "-w", "--", str(dx), str(dy)], 4, env=self._ydotool_env
                )
                if rc != 0:
                    self._tool_done(aid, name, False, summary=err or "scroll falhou")
                    return {"ok": False, "error": err or "ydotool scroll failed"}
                refreshed = await self._post_ui_refresh(args.get("screenshot_after", True))
                self._tool_done(aid, name, True, summary=f"Scroll {arrow} ×{amount}")
                return {"ok": True, "direction": direction, "amount": amount, "screen_refreshed": refreshed}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}
            finally:
                await self._ui_duck(False)

        # 17. ui_type (full Unicode / PT-BR via wtype + live typewriter HUD pill FX)
        if name == "ui_type":
            txt = str(args.get("text") or "")
            press_enter = bool(args.get("press_enter"))
            clear_first = bool(args.get("clear_first"))
            if not txt:
                return {"ok": False, "error": "empty text"}
            self._tool_start(aid, name, txt[:60] + (" ↵" if press_enter else ""))
            await self._ui_duck(True)
            try:
                mon = str((self._last_capture or {}).get("monitor") or focused_monitor_name())
                emit({
                    "type": "pointer_fx",
                    "kind": "type",
                    "monitor": mon,
                    "text": txt[:72],
                    "enter": press_enter,
                    "label": "Digitando",
                })
                if clear_first:
                    await self._run_subproc(
                        ["ydotool", "key", "29:1", "30:1", "30:0", "29:0", "14:1", "14:0"],
                        3, env=self._ydotool_env,
                    )
                    await asyncio.sleep(0.03)
                rc, _, err = await self._run_subproc(["wtype", "--", txt], 6)
                if rc != 0:
                    await self._run_subproc(["wl-copy", "--", txt], 3)
                    await asyncio.sleep(0.03)
                    rc, _, err = await self._run_subproc(
                        ["ydotool", "key", "29:1", "47:1", "47:0", "29:0"],
                        3, env=self._ydotool_env,
                    )
                if rc == 0 and press_enter:
                    await asyncio.sleep(0.03)
                    await self._run_subproc(["ydotool", "key", "28:1", "28:0"], 3, env=self._ydotool_env)
                if rc != 0:
                    self._tool_done(aid, name, False, summary=err or "digitação falhou")
                    return {"ok": False, "error": err or "type failed"}
                refreshed = await self._post_ui_refresh(args.get("screenshot_after", True))
                self._tool_done(aid, name, True, summary=f"{len(txt)} chars" + (" + Enter" if press_enter else ""), preview=txt)
                return {"ok": True, "chars": len(txt), "screen_refreshed": refreshed}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}
            finally:
                await self._ui_duck(False)

        # 18. ui_key (special keys & modifier shortcuts + mechanical keycap pop FX)
        if name == "ui_key":
            combo = str(args.get("keys") or "").strip()
            repeat = max(1, min(10, int(args.get("repeat") or 1)))
            if not combo:
                return {"ok": False, "error": "empty keys"}
            self._tool_start(aid, name, combo + (f" ×{repeat}" if repeat > 1 else ""))
            await self._ui_duck(True)
            try:
                codes = parse_key_combo(combo)
                mon = str((self._last_capture or {}).get("monitor") or focused_monitor_name())
                key_names = [p.strip().capitalize() for p in re.split(r"[+\s]+", combo) if p.strip()]
                emit({
                    "type": "pointer_fx",
                    "kind": "key",
                    "monitor": mon,
                    "keys": key_names,
                    "repeat": repeat,
                    "label": combo,
                })
                seq: list[str] = []
                for _ in range(repeat):
                    for c in codes:
                        seq.append(f"{c}:1")
                    for c in reversed(codes):
                        seq.append(f"{c}:0")
                rc, _, err = await self._run_subproc(["ydotool", "key", "-d", "18", *seq], 5, env=self._ydotool_env)
                if rc != 0:
                    self._tool_done(aid, name, False, summary=err or "ydotool key falhou")
                    return {"ok": False, "error": err or "ydotool key failed"}
                refreshed = await self._post_ui_refresh(args.get("screenshot_after", True))
                self._tool_done(aid, name, True, summary=combo)
                return {"ok": True, "keys": combo, "repeat": repeat, "screen_refreshed": refreshed}
            except Exception as e:
                self._tool_done(aid, name, False, summary=str(e))
                return {"ok": False, "error": str(e)}
            finally:
                await self._ui_duck(False)

        return {"ok": False, "error": f"unknown tool: {name}"}

    async def _handle_tool_call(self, tool_call: dict[str, Any]) -> None:
        calls = tool_call.get("functionCalls") or []
        if not calls:
            return
        self.set_state("thinking")
        responses = []
        for call in calls:
            self._action_seq += 1
            cid = str(call.get("id") or f"act-{self._action_seq}")
            cname = str(call.get("name") or "")
            cargs = call.get("args") or {}
            result = await self._exec_tool(cid, cname, cargs)
            responses.append({
                "id": cid,
                "name": cname,
                "response": result,
            })
        await self._ws_send({
            "toolResponse": {
                "functionResponses": responses
            }
        })

    def _emit_grounding(self, meta: dict[str, Any]) -> None:
        queries = meta.get("webSearchQueries") or []
        clean_q = [str(q).strip() for q in queries if str(q).strip()]
        if clean_q:
            emit({"type": "search_queries", "queries": clean_q[:4]})

        chunks = meta.get("groundingChunks") or []
        items = []
        seen = set()
        for ch in chunks:
            web = ch.get("web") if isinstance(ch, dict) else None
            if not web:
                continue
            url = str(web.get("uri") or "").strip()
            title = str(web.get("title") or "").strip()
            if not url.startswith("http") or url in seen:
                continue
            seen.add(url)
            items.append({"title": title or url, "url": url})
            if len(items) >= 6:
                break
        if items:
            emit({"type": "sources", "items": items})

    def _cleanup_previews(self) -> None:
        for pf in self._preview_files:
            with contextlib.suppress(Exception):
                pf.unlink()
        self._preview_files.clear()

    async def run(self) -> int:
        api_key = load_api_key()
        if not api_key:
            emit({"type": "error", "code": "need_key", "message": "GEMINI_API_KEY não configurada"})
            return 2

        self.set_state("connecting")
        ws_url = f"{WS_BASE}?key={urllib.parse.quote(api_key, safe='')}"

        self.player.start()
        stdin_task = asyncio.create_task(self._stdin_loop())
        levels_task = asyncio.create_task(self._levels_loop())

        try:
            async with websockets.connect(
                ws_url,
                max_size=16 * 1024 * 1024,
                ping_interval=20,
                ping_timeout=20,
            ) as ws:
                self.ws = ws
                setup_msg = {
                    "setup": {
                        "model": f"models/{MODEL}",
                        "generationConfig": {
                            "responseModalities": ["AUDIO"],
                            "speechConfig": {
                                "voiceConfig": {
                                    "prebuiltVoiceConfig": {
                                        "voiceName": self.voice
                                    }
                                }
                            },
                        },
                        "systemInstruction": {
                            "parts": [{"text": SYSTEM_INSTRUCTION}]
                        },
                        "inputAudioTranscription": {},
                        "outputAudioTranscription": {},
                        "tools": [
                            {"googleSearch": {}},
                            {"functionDeclarations": TOOL_DECLARATIONS},
                        ],
                    }
                }
                await ws.send(json.dumps(setup_msg))

                raw_setup = await asyncio.wait_for(ws.recv(), timeout=15.0)
                first = json.loads(raw_setup)
                if "setupComplete" not in first:
                    emit({"type": "error", "code": "setup", "message": str(first)[:220]})
                    return 1

                await self.mic.start()
                self.set_state("listening")

                async for raw in ws:
                    if not self.running:
                        break
                    try:
                        msg = json.loads(raw)
                    except Exception:
                        continue

                    if "toolCall" in msg:
                        asyncio.create_task(self._handle_tool_call(msg["toolCall"]))

                    sc = msg.get("serverContent")
                    if not sc:
                        continue

                    if sc.get("interrupted"):
                        await self.player.flush_interrupt()
                        self._turn_ai_started = False
                        self._turn_complete = False
                        self.set_state("listening")
                        emit({"type": "interrupted"})

                    in_tr = sc.get("inputTranscription")
                    if in_tr and in_tr.get("text"):
                        txt = str(in_tr["text"])
                        self._turn_complete = False
                        emit({
                            "type": "user_text",
                            "text": txt,
                            "append": self._turn_user_started,
                        })
                        self._turn_user_started = True

                    out_tr = sc.get("outputTranscription")
                    if out_tr and out_tr.get("text"):
                        txt = str(out_tr["text"])
                        self._turn_complete = False
                        if not self._turn_ai_started:
                            self._turn_user_started = False
                        emit({
                            "type": "ai_text",
                            "text": txt,
                            "append": self._turn_ai_started,
                        })
                        self._turn_ai_started = True

                    gm = sc.get("groundingMetadata")
                    if gm:
                        self._emit_grounding(gm)

                    mt = sc.get("modelTurn")
                    if mt and mt.get("parts"):
                        for part in mt["parts"]:
                            inline = part.get("inlineData")
                            if inline and inline.get("data"):
                                mime = str(inline.get("mimeType") or "")
                                if "audio" in mime:
                                    pcm = base64.b64decode(inline["data"])
                                    self.set_state("speaking")
                                    await self.player.feed(pcm)

                    if sc.get("turnComplete"):
                        self._turn_user_started = False
                        self._turn_ai_started = False
                        self._turn_complete = True
                        emit({"type": "turn_complete"})
                        if not self.player.playing:
                            self.set_state("listening")

        except websockets.exceptions.InvalidStatus as e:
            code = getattr(getattr(e, "response", None), "status_code", 0)
            detail = f"HTTP {code} — verifique sua GEMINI_API_KEY" if code in (401, 403) else str(e)
            emit({"type": "error", "code": "auth" if code in (401, 403) else "ws", "message": detail})
            return 1
        except Exception as e:
            if self.running:
                emit({"type": "error", "code": "ws", "message": str(e)[:220]})
                return 1
        finally:
            self.running = False
            self.ws = None
            levels_task.cancel()
            stdin_task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await levels_task
            with contextlib.suppress(asyncio.CancelledError):
                await stdin_task
            await self.mic.stop()
            await self.player.close()
            self._cleanup_previews()
        return 0


def main() -> int:
    voice = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] else DEFAULT_VOICE
    volume = 1.0
    if len(sys.argv) > 2 and sys.argv[2]:
        try:
            volume = max(0.0, min(1.5, float(sys.argv[2])))
        except Exception:
            volume = 1.0
    daemon = GeminiAssistantDaemon(voice, volume=volume)
    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)

    for sig in (signal.SIGTERM, signal.SIGINT):
        with contextlib.suppress(NotImplementedError):
            loop.add_signal_handler(sig, lambda: setattr(daemon, "running", False))

    try:
        return loop.run_until_complete(daemon.run())
    finally:
        loop.close()


if __name__ == "__main__":
    sys.exit(main())
