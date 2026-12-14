#!/usr/bin/env python3
"""
Real-time Gemini 4 Live voice assistant daemon for Quickshell.

Protocol (JSON-lines over stdin / stdout):
  stdin  -> {"cmd": "mute_mic", "muted": bool}
         -> {"cmd": "interrupt"}
         -> {"cmd": "text", "text": "..."}
         -> {"cmd": "voice", "voice": "Aoede"}
         -> {"cmd": "stop"}
  stdout <- {"type": "state", "state": "connecting|listening|thinking|speaking|error"}
         <- {"type": "levels", "mic": 0..1, "ai": 0..1, "bars": [9 floats]}
         <- {"type": "user_text", "text": "...", "append": bool}
         <- {"type": "ai_text", "text": "...", "append": bool}
         <- {"type": "tool_start", "name": "...", "detail": "..."}
         <- {"type": "tool_done", "name": "...", "ok": bool}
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
    from PIL import Image
except ImportError:
    Image = None  # type: ignore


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

SYSTEM_INSTRUCTION = (
    "Você é um assistente pessoal rápido por voz no Linux (Arch Linux com Hyprland), "
    "falando português do Brasil de forma natural, direta e concisa.\n"
    "- Responda de modo objetivo e falado (evite markdown pesado, listas gigantes ou "
    "ler URLs em voz alta; seja natural como numa conversa real).\n"
    "- Use Google Search sempre que precisar de informações atuais, notícias, clima, "
    "preços ou pesquisas na web.\n"
    "- Você tem acesso direto a ferramentas para controlar e investigar este PC "
    "(executar comandos shell, abrir URLs/apps, controlar áudio/volume, ler/escrever "
    "clipboard, controlar janelas do Hyprland e capturar print da tela). Use-as "
    "diretamente quando o usuário pedir algo no computador.\n"
    "- Se o usuário perguntar sobre algo visível na tela, chame capture_screen primeiro.\n"
    "- Mantenha as respostas curtas e claras, a menos que o usuário peça detalhes."
)

TOOL_DECLARATIONS = [
    {
        "name": "run_shell",
        "description": (
            "Executa um comando bash neste PC Linux (Arch + Hyprland) para investigar "
            "informações do sistema, arquivos, processos, rede ou fazer alterações pedidas "
            "pelo usuário. Retorna stdout, stderr e código de saída."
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
        "description": "Abre um aplicativo gráfico ou comando em segundo plano (ex: firefox, spotify, kitty, discord).",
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
        "name": "control_audio",
        "description": "Consulta ou altera o volume e mute do áudio padrão (PipeWire/wpctl).",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": "Uma de: get, set_volume, adjust_volume, mute, unmute, toggle_mute.",
                },
                "value": {
                    "type": "NUMBER",
                    "description": "Percentual (0 a 150 para set_volume, ou delta como 10 / -10 para adjust_volume).",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "clipboard",
        "description": "Lê o conteúdo atual da área de transferência ou copia um texto para ela.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": "read ou write.",
                },
                "text": {
                    "type": "STRING",
                    "description": "Texto a copiar quando action='write'.",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "control_hyprland",
        "description": "Controla janelas/workspaces no Hyprland ou consulta a janela ativa.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "action": {
                    "type": "STRING",
                    "description": "active_window, workspaces, ou focus_workspace.",
                },
                "workspace": {
                    "type": "INTEGER",
                    "description": "Número do workspace quando action='focus_workspace'.",
                },
            },
            "required": ["action"],
        },
    },
    {
        "name": "capture_screen",
        "description": (
            "Captura um print da tela atual do usuário e envia a imagem imediatamente para "
            "você enxergar. Use quando o usuário perguntar sobre algo visível na tela."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "monitor": {
                    "type": "STRING",
                    "description": "Opcional: nome do monitor (ex: DP-2 ou HDMI-A-1). Vazio captura o monitor focado.",
                }
            },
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


def pcm_rms(data: bytes) -> float:
    n = len(data) // 2
    if n == 0:
        return 0.0
    # sample every 4th sample for ultra-low CPU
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
    # perceptually curved 0..1 level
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


def focused_monitor_name() -> str:
    try:
        res = subprocess.run(
            ["hyprctl", "-j", "monitors"],
            capture_output=True,
            text=True,
            timeout=2.0,
        )
        if res.returncode == 0:
            mons = json.loads(res.stdout)
            for m in mons:
                if m.get("focused"):
                    return str(m.get("name") or "")
            if mons:
                return str(mons[0].get("name") or "")
    except Exception:
        pass
    return ""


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
        """Instantly stop playback and drop all buffered audio (<30ms barge-in)."""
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
                    # flush tail bytes padded to alignment if any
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
    """
    Captures 16kHz mono PCM from all non-monitor PipeWire sources in parallel
    and locks onto whichever mic actually receives speech (or default if only 1).
    """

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
            sources = [""]  # default PipeWire source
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
            # Switch active mic if another source is clearly louder (handles idle headset dongles)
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
            # Fast attack, smooth release for fluid 30fps motion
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

    # ---- PC tool execution (direct, no confirmation) ------------------------

    async def _exec_tool(self, name: str, args: dict[str, Any]) -> dict[str, Any]:
        if name == "run_shell":
            command = str(args.get("command") or "").strip()
            if not command:
                return {"ok": False, "error": "empty command"}
            emit({"type": "tool_start", "name": name, "detail": command[:60]})
            try:
                proc = await asyncio.create_subprocess_exec(
                    "bash", "-c", command,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.PIPE,
                )
                try:
                    out_b, err_b = await asyncio.wait_for(proc.communicate(), timeout=15.0)
                except asyncio.TimeoutError:
                    with contextlib.suppress(Exception):
                        proc.kill()
                    emit({"type": "tool_done", "name": name, "ok": False})
                    return {"ok": False, "error": "command timed out after 15s"}
                stdout = out_b.decode("utf-8", errors="replace").strip()[:4000]
                stderr = err_b.decode("utf-8", errors="replace").strip()[:1500]
                ok = proc.returncode == 0
                emit({"type": "tool_done", "name": name, "ok": ok})
                return {
                    "ok": ok,
                    "exit_code": proc.returncode,
                    "stdout": stdout,
                    "stderr": stderr,
                }
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        if name == "open_url":
            url = str(args.get("url") or "").strip()
            if not re.match(r"^https?://", url):
                return {"ok": False, "error": "URL must start with http:// or https://"}
            emit({"type": "tool_start", "name": name, "detail": url[:60]})
            try:
                subprocess.Popen(
                    ["xdg-open", url],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                emit({"type": "tool_done", "name": name, "ok": True})
                return {"ok": True, "opened": url}
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        if name == "launch_app":
            command = str(args.get("command") or "").strip()
            if not command:
                return {"ok": False, "error": "empty command"}
            emit({"type": "tool_start", "name": name, "detail": command[:50]})
            try:
                subprocess.Popen(
                    ["setsid", "-f", "bash", "-c", command],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                emit({"type": "tool_done", "name": name, "ok": True})
                return {"ok": True, "launched": command}
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        if name == "control_audio":
            action = str(args.get("action") or "get").strip().lower()
            val = args.get("value")
            emit({"type": "tool_start", "name": name, "detail": action})
            try:
                if action == "set_volume" and val is not None:
                    pct = max(0, min(150, int(round(float(val)))))
                    subprocess.run(["wpctl", "set-volume", "-l", "1.5", "@DEFAULT_AUDIO_SINK@", f"{pct}%"], timeout=3)
                elif action == "adjust_volume" and val is not None:
                    delta = int(round(float(val)))
                    arg = f"{abs(delta)}%+" if delta >= 0 else f"{abs(delta)}%-"
                    subprocess.run(["wpctl", "set-volume", "-l", "1.5", "@DEFAULT_AUDIO_SINK@", arg], timeout=3)
                elif action == "mute":
                    subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1"], timeout=3)
                elif action == "unmute":
                    subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"], timeout=3)
                elif action == "toggle_mute":
                    subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], timeout=3)
                res = subprocess.run(
                    ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"],
                    capture_output=True, text=True, timeout=3,
                )
                emit({"type": "tool_done", "name": name, "ok": True})
                return {"ok": True, "status": res.stdout.strip()}
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        if name == "clipboard":
            action = str(args.get("action") or "read").strip().lower()
            emit({"type": "tool_start", "name": name, "detail": action})
            try:
                if action == "write":
                    txt = str(args.get("text") or "")
                    subprocess.run(["wl-copy", "--", txt], timeout=3)
                    emit({"type": "tool_done", "name": name, "ok": True})
                    return {"ok": True, "chars": len(txt)}
                res = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, text=True, timeout=3)
                emit({"type": "tool_done", "name": name, "ok": True})
                return {"ok": True, "text": res.stdout[:4000]}
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        if name == "control_hyprland":
            action = str(args.get("action") or "active_window").strip().lower()
            emit({"type": "tool_start", "name": name, "detail": action})
            try:
                if action == "focus_workspace":
                    ws = int(args.get("workspace") or 1)
                    subprocess.run(
                        ["hyprctl", "dispatch", "workspace", str(ws)],
                        capture_output=True, text=True, timeout=3,
                    )
                    emit({"type": "tool_done", "name": name, "ok": True})
                    return {"ok": True, "workspace": ws}
                cmd = ["hyprctl", "-j", "workspaces"] if action == "workspaces" else ["hyprctl", "-j", "activewindow"]
                res = subprocess.run(cmd, capture_output=True, text=True, timeout=3)
                emit({"type": "tool_done", "name": name, "ok": True})
                return {"ok": True, "output": res.stdout[:4000]}
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        if name == "capture_screen":
            mon = str(args.get("monitor") or "").strip() or focused_monitor_name()
            emit({"type": "tool_start", "name": name, "detail": mon or "screen"})
            try:
                fd, tmp_name = tempfile.mkstemp(prefix="qs-assist-", suffix=".png")
                os.close(fd)
                tmp_png = Path(tmp_name)
                cmd = ["grim"]
                if mon:
                    cmd += ["-o", mon]
                cmd.append(str(tmp_png))
                res = subprocess.run(cmd, capture_output=True, timeout=5)
                if res.returncode != 0 or not tmp_png.is_file():
                    emit({"type": "tool_done", "name": name, "ok": False})
                    return {"ok": False, "error": "grim capture failed"}
                try:
                    if Image is not None:
                        im = Image.open(tmp_png).convert("RGB")
                        im.thumbnail((1280, 1280))
                        buf = io.BytesIO()
                        im.save(buf, format="JPEG", quality=82)
                        jpeg_bytes = buf.getvalue()
                        mime = "image/jpeg"
                    else:
                        jpeg_bytes = tmp_png.read_bytes()
                        mime = "image/png"
                finally:
                    with contextlib.suppress(Exception):
                        tmp_png.unlink()

                b64 = base64.b64encode(jpeg_bytes).decode("ascii")
                await self._ws_send({
                    "realtimeInput": {
                        "video": {"mimeType": mime, "data": b64}
                    }
                })
                emit({"type": "tool_done", "name": name, "ok": True})
                return {"ok": True, "monitor": mon, "note": "Screenshot sent in video stream."}
            except Exception as e:
                emit({"type": "tool_done", "name": name, "ok": False})
                return {"ok": False, "error": str(e)}

        return {"ok": False, "error": f"unknown tool: {name}"}

    async def _handle_tool_call(self, tool_call: dict[str, Any]) -> None:
        calls = tool_call.get("functionCalls") or []
        if not calls:
            return
        self.set_state("thinking")
        responses = []
        for call in calls:
            cid = call.get("id", "")
            cname = call.get("name", "")
            cargs = call.get("args") or {}
            result = await self._exec_tool(cname, cargs)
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

    def _emit_grounding_sources(self, meta: dict[str, Any]) -> None:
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
            if len(items) >= 5:
                break
        if items:
            emit({"type": "sources", "items": items})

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

                # wait for setupComplete before streaming microphone audio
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
                        self._emit_grounding_sources(gm)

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
