pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// One GitHub poller for the whole shell (shared across all monitors).
//
// Phase 1 runs 3 gh calls in parallel (~0.6s total):
//   - GraphQL: viewer's open PRs + check rollup + PRs awaiting viewer's review
//   - REST:    unread notifications (PR, CheckSuite, Issue, Release, Discussion)
//   - REST:    viewer's recently pushed repos (cached for 5 min unless forced)
//
// Phase 2 fans out workflow-run fetches across 3 parallel Process workers
// (never restarting a Process synchronously inside its own exit handler, which
// used to stall polls for 30s). A poll generation counter discards stale
// callbacks after a cancel/timeout/force-refresh.
Item {
  id: root

  // ---------- published state ----------
  property string login: ""
  property var prs: []
  property var reviewRequests: []
  property var notifications: []
  property var runs: []          // active (in_progress / queued / waiting)
  property var recentRuns: []    // most recent completed runs across active repos
  property bool loading: false
  property string error: ""
  property double lastUpdated: 0
  property bool available: true

  // number of open GithubPill panels, so a new notification only toasts once
  property int panelsOpen: 0

  // notification dedupe: `<thread id>|<updated_at>`
  property var seenNotifIds: ({})
  property bool primed: false

  readonly property int prCount: root.prs.length
  readonly property int reviewCount: root.reviewRequests.length
  readonly property int unreadCount: root.notifications.length
  readonly property int runningCount: root.runs.length
  readonly property int activeRunningCount: {
    let n = 0;
    for (let i = 0; i < root.runs.length; i++)
      if (root.runs[i].status === "in_progress") n++;
    return n;
  }
  readonly property int inboxCount: root.unreadCount + root.reviewCount

  // ---------- internals ----------
  property int _pollGen: 0
  property bool _busy: false
  property bool _failed: false
  property string _lastErr: ""
  property int _phase1Pending: 0
  property var _repos: []
  property int _repoIndex: 0
  property int _runWorkersBusy: 0
  property var _runAccum: []
  property var _recentRunAccum: []
  property var recentRepos: []
  property double reposUpdated: 0

  readonly property string prQuery:
    'query { viewer { login pullRequests(first: 50, states: OPEN, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { number title url isDraft reviewDecision updatedAt headRefName repository { nameWithOwner } commits(last: 1) { nodes { commit { statusCheckRollup { state contexts(first: 30) { nodes { __typename ... on CheckRun { name status conclusion } ... on StatusContext { context state } } } } } } } } } } reviewRequests: search(query: "is:open is:pr review-requested:@me -author:@me", type: ISSUE, first: 20) { nodes { ... on PullRequest { number title url isDraft updatedAt headRefName author { login } repository { nameWithOwner } commits(last: 1) { nodes { commit { statusCheckRollup { state } } } } } } } }'

  // ---------- public API ----------
  function refresh() {
    if (root._busy || !root.available) return;
    root.startPoll(false);
  }

  // Always-available manual refresh: cancels any in-flight/stalled poll,
  // clears the repo cache and `available` latch, and starts cleanly.
  function forceRefresh() {
    root._pollGen++;
    root._busy = false;
    root.available = true;
    root.reposUpdated = 0;
    pollTimeout.stop();
    prProc.running = false;
    notifProc.running = false;
    repoProc.running = false;
    runWorker0.running = false;
    runWorker1.running = false;
    runWorker2.running = false;
    Qt.callLater(() => root.startPoll(true));
  }

  function retry() { root.forceRefresh(); }

  function markRead(threadId) {
    const id = String(threadId || "");
    if (!/^\d+$/.test(id)) return;
    const next = [];
    for (let i = 0; i < root.notifications.length; i++) {
      const n = root.notifications[i];
      if (n.id !== id) next.push(n);
    }
    root.notifications = next;
    Quickshell.execDetached(["gh", "api", "-X", "PATCH", "notifications/threads/" + id]);
  }

  function markAllRead() {
    if (root.notifications.length === 0) return;
    root.notifications = [];
    Quickshell.execDetached(["gh", "api", "-X", "PUT", "notifications", "-f", "read=true"]);
  }

  // ---------- poll lifecycle ----------
  function startPoll(forceRepos) {
    if (root._busy || !root.available) return;
    const gen = ++root._pollGen;
    root._busy = true;
    root.loading = true;
    root.error = "";
    root._failed = false;
    root._lastErr = "";
    root._repos = [];
    root._repoIndex = 0;
    root._runWorkersBusy = 0;
    root._runAccum = [];
    root._recentRunAccum = [];

    const needRepos = forceRepos
        || root.recentRepos.length === 0
        || (Date.now() - root.reposUpdated) >= 300000;
    root._phase1Pending = needRepos ? 3 : 2;

    root.launchProc(prProc, gen);
    root.launchProc(notifProc, gen);
    if (needRepos) root.launchProc(repoProc, gen);

    pollTimeout.restart();
  }

  function launchProc(p, gen) {
    p.gen = gen;
    p.handled = false;
    p.exited = false;
    p.outDone = false;
    p.errDone = false;
    p.exitCode = -1;
    p.raw = "";
    p.errRaw = "";
    p.startedAny = false;
    p.running = true;
  }

  function fail(message) {
    root._failed = true;
    if (root._lastErr === "" && message) root._lastErr = message;
  }

  function phase1Done(gen) {
    if (!root._busy || gen !== root._pollGen) return;
    root._phase1Pending--;
    if (root._phase1Pending > 0) return;
    // publish Phase 1 timestamp right away so the panel updates immediately
    root.lastUpdated = Date.now();
    root.startRuns(gen);
  }

  // ---------- Phase 1: PRs & Review Requests ----------
  function afterPrs() {
    if (!root._busy || prProc.gen !== root._pollGen) return;
    if (prProc.handled || !prProc.exited || !prProc.outDone || !prProc.errDone) return;
    prProc.handled = true;

    if (prProc.errRaw !== "") root._lastErr = prProc.errRaw;
    let data = null;
    if (prProc.exitCode === 0 && prProc.raw !== "") {
      try { data = JSON.parse(prProc.raw); } catch (e) { data = null; }
    }
    const viewer = data && data.data ? data.data.viewer : null;
    if (viewer) {
      root.login = viewer.login || root.login;
      const nodes = viewer.pullRequests && viewer.pullRequests.nodes
          ? viewer.pullRequests.nodes : [];
      const out = [];
      for (const n of nodes) if (n) out.push(root.prRecord(n));
      root.prs = out;

      const rNodes = data.data.reviewRequests && data.data.reviewRequests.nodes
          ? data.data.reviewRequests.nodes : [];
      const revs = [];
      for (const n of rNodes) if (n && n.number) revs.push(root.reviewRecord(n));
      root.reviewRequests = revs;
    } else {
      root.fail(prProc.errRaw || "gh PR query failed");
    }
    root.phase1Done(prProc.gen);
  }

  function prRecord(n) {
    const commit = n.commits && n.commits.nodes && n.commits.nodes[0]
        ? n.commits.nodes[0].commit : null;
    const rollup = commit ? commit.statusCheckRollup : null;
    const contexts = rollup && rollup.contexts && rollup.contexts.nodes
        ? rollup.contexts.nodes : [];

    let running = 0, failed = 0, passed = 0;
    for (const c of contexts) {
      if (c.__typename === "CheckRun") {
        if (c.status === "COMPLETED") {
          if (["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED",
               "STARTUP_FAILURE"].indexOf(c.conclusion) >= 0) failed++;
          else if (["SUCCESS", "NEUTRAL", "SKIPPED"].indexOf(c.conclusion) >= 0) passed++;
        } else if (["IN_PROGRESS", "QUEUED", "WAITING", "REQUESTED", "PENDING"].indexOf(c.status) >= 0) {
          running++;
        }
      } else {
        const s = c.state || "";
        if (s === "PENDING" || s === "EXPECTED") running++;
        else if (s === "FAILURE" || s === "ERROR") failed++;
        else if (s === "SUCCESS") passed++;
      }
    }

    let checksState = "none";
    if (running > 0) checksState = "running";
    else if (failed > 0) checksState = "failed";
    else if (passed > 0) checksState = "passed";
    else if (rollup && rollup.state) {
      if (rollup.state === "SUCCESS") checksState = "passed";
      else if (rollup.state === "FAILURE" || rollup.state === "ERROR") checksState = "failed";
      else if (rollup.state === "PENDING" || rollup.state === "EXPECTED") checksState = "running";
    }

    return {
      repo: n.repository && n.repository.nameWithOwner ? n.repository.nameWithOwner : "",
      number: n.number,
      title: n.title || "",
      branch: n.headRefName || "",
      url: n.url || "",
      isDraft: n.isDraft === true,
      reviewDecision: n.reviewDecision || "",
      updatedAt: n.updatedAt || "",
      checksState: checksState,
      checksPassed: passed,
      checksFailed: failed,
      checksRunning: running,
    };
  }

  function reviewRecord(n) {
    const commit = n.commits && n.commits.nodes && n.commits.nodes[0]
        ? n.commits.nodes[0].commit : null;
    const st = commit && commit.statusCheckRollup ? commit.statusCheckRollup.state : "";
    let checksState = "none";
    if (st === "SUCCESS") checksState = "passed";
    else if (st === "FAILURE" || st === "ERROR") checksState = "failed";
    else if (st === "PENDING" || st === "EXPECTED") checksState = "running";
    return {
      repo: n.repository && n.repository.nameWithOwner ? n.repository.nameWithOwner : "",
      number: n.number,
      title: n.title || "",
      branch: n.headRefName || "",
      author: n.author && n.author.login ? n.author.login : "",
      url: n.url || "",
      isDraft: n.isDraft === true,
      updatedAt: n.updatedAt || "",
      checksState: checksState,
    };
  }

  // ---------- Phase 1: Notifications ----------
  function afterNotifications() {
    if (!root._busy || notifProc.gen !== root._pollGen) return;
    if (notifProc.handled || !notifProc.exited || !notifProc.outDone || !notifProc.errDone) return;
    notifProc.handled = true;

    if (notifProc.errRaw !== "") root._lastErr = notifProc.errRaw;
    let arr = null;
    if (notifProc.exitCode === 0) {
      try { arr = JSON.parse(notifProc.raw); } catch (e) { arr = null; }
    }
    if (Array.isArray(arr)) {
      const list = [];
      for (const n of arr) {
        if (!n.unread) continue;
        const type = n.subject && n.subject.type ? n.subject.type : "";
        const repo = n.repository && n.repository.full_name ? n.repository.full_name : "";
        if (repo === "") continue;
        list.push({
          id: String(n.id || ""),
          type: type,
          reason: n.reason || "",
          repo: repo,
          title: (n.subject && n.subject.title) || "",
          url: root.notifUrl(n, type, repo),
          updatedAt: n.updated_at || "",
        });
      }
      root.notifications = list;
      if (!root.primed) {
        root.primeSeen(list);
        root.primed = true;
      } else {
        root.toastNew(list);
      }
    } else {
      root.fail(notifProc.errRaw || "gh notifications query failed");
    }
    root.phase1Done(notifProc.gen);
  }

  function notifKey(n) { return n.id + "|" + n.updatedAt; }

  function primeSeen(list) {
    const keys = {};
    for (const n of list) keys[root.notifKey(n)] = true;
    root.seenNotifIds = keys;
  }

  function toastNew(list) {
    const current = {};
    for (const n of list) current[root.notifKey(n)] = true;

    if (root.panelsOpen === 0) {
      for (const n of list) {
        const key = root.notifKey(n);
        if (root.seenNotifIds[key]) continue;
        const body = (n.title || "new activity")
            + (n.reason !== "" ? " · " + n.reason : "");
        Quickshell.execDetached(["notify-send", "-u", "low", "-a", "GitHub",
                                 "--", "GitHub — " + n.repo, body]);
      }
    }
    root.seenNotifIds = current;
  }

  function notifUrl(n, type, repo) {
    const raw = n.subject && (n.subject.url || n.subject.latest_comment_url)
        ? (n.subject.url || n.subject.latest_comment_url) : "";
    const num = String(raw).split("/").pop();
    if (type === "PullRequest") {
      if (/^[0-9]+$/.test(num)) return "https://github.com/" + repo + "/pull/" + num;
      return "https://github.com/" + repo + "/pulls";
    }
    if (type === "Issue") {
      if (/^[0-9]+$/.test(num)) return "https://github.com/" + repo + "/issues/" + num;
      return "https://github.com/" + repo + "/issues";
    }
    if (type === "Release") return "https://github.com/" + repo + "/releases";
    if (type === "Discussion") return "https://github.com/" + repo + "/discussions";
    if (type === "CheckSuite") return "https://github.com/" + repo + "/actions";
    return "https://github.com/" + repo;
  }

  // ---------- Phase 1: Recent Repos ----------
  function afterRepos() {
    if (!root._busy || repoProc.gen !== root._pollGen) return;
    if (repoProc.handled || !repoProc.exited || !repoProc.outDone || !repoProc.errDone) return;
    repoProc.handled = true;

    if (repoProc.errRaw !== "") root._lastErr = repoProc.errRaw;
    let arr = null;
    if (repoProc.exitCode === 0) {
      try { arr = JSON.parse(repoProc.raw); } catch (e) { arr = null; }
    }
    if (Array.isArray(arr)) {
      const now = Date.now();
      const out = [];
      for (const r of arr) {
        if (!r || !r.full_name) continue;
        const pushed = Date.parse(r.pushed_at || "");
        if (!isNaN(pushed) && now - pushed > 14 * 24 * 3600 * 1000) continue;
        out.push(r.full_name);
        if (out.length >= 8) break;
      }
      root.recentRepos = out.length > 0
          ? out : arr.filter(r => r && r.full_name).slice(0, 5).map(r => r.full_name);
      root.reposUpdated = now;
    } else {
      root.fail(repoProc.errRaw || "gh repository query failed");
    }
    root.phase1Done(repoProc.gen);
  }

  // ---------- Phase 2: Parallel Actions Runs ----------
  function startRuns(gen) {
    const repos = [];
    const addRepo = r => {
      if (r && /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(r) && repos.indexOf(r) < 0)
        repos.push(r);
    };
    for (const p of root.prs) addRepo(p.repo);
    for (const r of root.reviewRequests) addRepo(r.repo);
    for (const n of root.notifications) addRepo(n.repo);
    for (const r of root.recentRepos) addRepo(r);

    root._repos = repos.slice(0, 8);
    root._repoIndex = 0;
    root._runWorkersBusy = 0;
    root._runAccum = [];
    root._recentRunAccum = [];

    if (root._repos.length === 0) {
      root.runs = [];
      root.recentRuns = [];
      root.finishPoll(gen);
      return;
    }

    const workers = [runWorker0, runWorker1, runWorker2];
    for (let i = 0; i < workers.length; i++) root.dispatchRunWorker(workers[i], gen);
  }

  function dispatchRunWorker(worker, gen) {
    if (!root._busy || gen !== root._pollGen) return;
    if (root._repoIndex >= root._repos.length) {
      if (root._runWorkersBusy === 0) root.finalizeRuns(gen);
      return;
    }
    const repo = root._repos[root._repoIndex++];
    root._runWorkersBusy++;
    worker.repo = repo;
    worker.command = ["gh", "api", "repos/" + repo + "/actions/runs?per_page=10"];
    root.launchProc(worker, gen);
  }

  function afterRunWorker(worker) {
    if (!root._busy || worker.gen !== root._pollGen) return;
    if (worker.handled || !worker.exited || !worker.outDone || !worker.errDone) return;
    worker.handled = true;
    root._runWorkersBusy = Math.max(0, root._runWorkersBusy - 1);

    const repo = worker.repo;
    let data = null;
    if (worker.exitCode === 0 && worker.raw !== "") {
      try { data = JSON.parse(worker.raw); } catch (e) { data = null; }
    }
    if (data && Array.isArray(data.workflow_runs)) {
      let completedForRepo = 0;
      for (const r of data.workflow_runs) {
        if (!r || !r.status) continue;
        const rec = {
          id: String(r.id || ""),
          repo: repo,
          name: r.name || r.workflow_name || "workflow",
          branch: r.head_branch || "",
          status: r.status,
          conclusion: r.conclusion || "",
          url: r.html_url || ("https://github.com/" + repo + "/actions/runs/" + r.id),
          createdAt: r.created_at || "",
          updatedAt: r.updated_at || r.created_at || "",
        };
        if (r.status !== "completed") {
          root._runAccum.push(rec);
        } else if (completedForRepo < 3) {
          root._recentRunAccum.push(rec);
          completedForRepo++;
        }
      }
    }

    const gen = worker.gen;
    // defer next start past this Process's exit teardown so running=true is never dropped
    Qt.callLater(() => root.dispatchRunWorker(worker, gen));
  }

  function finalizeRuns(gen) {
    if (!root._busy || gen !== root._pollGen) return;
    // in_progress first, then queued/waiting, newest first within each group
    root._runAccum.sort((a, b) => {
      const ai = a.status === "in_progress" ? 0 : 1;
      const bi = b.status === "in_progress" ? 0 : 1;
      if (ai !== bi) return ai - bi;
      return (b.updatedAt || "").localeCompare(a.updatedAt || "");
    });
    root.runs = root._runAccum.slice(0, 10);

    root._recentRunAccum.sort((a, b) =>
        (b.updatedAt || "").localeCompare(a.updatedAt || ""));
    root.recentRuns = root._recentRunAccum.slice(0, 8);

    root.finishPoll(gen);
  }

  function finishPoll(gen) {
    if (gen !== root._pollGen) return;
    root._busy = false;
    root.loading = false;
    root.lastUpdated = Date.now();
    root.error = root._failed ? (root._lastErr || "GitHub refresh failed") : "";
    pollTimeout.stop();
  }

  // ---------- reusable Process worker component ----------
  component GhProc: Process {
    id: gp
    property int gen: 0
    property string repo: ""
    property bool startedAny: false
    property bool exited: false
    property bool outDone: false
    property bool errDone: false
    property bool handled: false
    property int exitCode: -1
    property string raw: ""
    property string errRaw: ""
    signal settled()

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        gp.raw = text;
        gp.outDone = true;
        gp.settled();
      }
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        gp.errRaw = text.trim();
        gp.errDone = true;
        gp.settled();
      }
    }
    onStarted: gp.startedAny = true
    onExited: code => {
      gp.startedAny = true;
      gp.exitCode = code;
      gp.exited = true;
      if (code === 127) root.available = false;
      gp.settled();
    }
  }

  GhProc {
    id: prProc
    command: ["gh", "api", "graphql", "-f", "query=" + root.prQuery]
    onSettled: root.afterPrs()
  }

  GhProc {
    id: notifProc
    command: ["gh", "api", "notifications?per_page=50"]
    onSettled: root.afterNotifications()
  }

  GhProc {
    id: repoProc
    command: ["gh", "api", "user/repos?per_page=100&sort=pushed&direction=desc"]
    onSettled: root.afterRepos()
  }

  GhProc { id: runWorker0; onSettled: root.afterRunWorker(runWorker0) }
  GhProc { id: runWorker1; onSettled: root.afterRunWorker(runWorker1) }
  GhProc { id: runWorker2; onSettled: root.afterRunWorker(runWorker2) }

  // Watchdog: cleanly terminates hung network calls without leaving _busy wedged
  Timer {
    id: pollTimeout
    interval: 25000
    onTriggered: {
      if (!root._busy) return;
      if (!prProc.startedAny && !notifProc.startedAny) root.available = false;
      root._pollGen++;
      root._busy = false;
      root.loading = false;
      root.error = "GitHub refresh timed out";
      prProc.running = false;
      notifProc.running = false;
      repoProc.running = false;
      runWorker0.running = false;
      runWorker1.running = false;
      runWorker2.running = false;
    }
  }

  Timer {
    interval: 60000
    running: root.available
    repeat: true
    onTriggered: root.refresh()
  }

  Component.onCompleted: root.refresh()
}
