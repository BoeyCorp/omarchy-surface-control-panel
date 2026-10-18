import QtQuick 6.11
import Quickshell
import Quickshell.Io

Item {
  id: root

  // Backward-compatible properties for ShellRoot.qml header pill & SurfaceControlPanel
  property int activeAgentCount: 0
  property string activeSummary: "Idle"
  property int claudeQuotaLeft: 100
  property int antigravityQuotaLeft: 100

  // Full Overview tab properties
  property int todayPrompts: 0
  property int todaySteps: 0
  property int todayTotalTokens: 0
  property int totalPrompts: 0
  property real todayCacheHitRate: 0
  property int todayCacheReadTokens: 0
  property var todayTokensByAgent: ({ claude: 0, antigravity: 0, codex: 0 })
  property var activeAgentCounts: ({ claude: 0, antigravity: 0, codex: 0 })
  property var activeSessions: []
  property var claudeOverview: ({ model: "Claude", activeCount: 0, state: "ok", message: "", quotaGroups: [] })
  property var antigravityOverview: ({ model: "Gemini", activeCount: 0, state: "ok", message: "", quotaGroups: [] })
  property var codexOverview: ({ model: "Codex", activeCount: 0, state: "ok", message: "", quotaGroups: [] })
  property var topTools: []

  function formatNumber(n) {
    if (n === undefined || n === null) return "0"
    var num = Number(n)
    if (isNaN(num)) return "0"
    if (num >= 1e9) return (num / 1e9).toFixed(2) + "B"
    if (num >= 1e6) return (num / 1e6).toFixed(1) + "M"
    if (num >= 1e3) return (num / 1e3).toFixed(1) + "K"
    return String(Math.round(num))
  }

  function refresh() {
    if (pollProc.running) return
    pollProc.running = true
  }

  function openAgentHub() {
    Quickshell.execDetached(["/usr/share/omarchy/bin/omarchy-shell", "shell", "toggle", "boeycorp.agent-hub", "{}"])
  }

  Process {
    id: pollProc
    property string outBuf: ""
    command: [
      "python3",
      "-c",
      "import json, os, glob, subprocess, datetime, time\n" +
      "hub_cache = os.path.expanduser('~/.cache/agent-hub/hub_scanner_cache.json')\n" +
      "scanner_script = '/home/boeyadmin/Projects/agent-hub/scripts/hub_scanner.py'\n" +
      "now = time.time()\n" +
      "if not os.path.exists(hub_cache) or (now - os.path.getmtime(hub_cache) > 60):\n" +
      "    if os.path.exists(scanner_script):\n" +
      "        try:\n" +
      "            subprocess.Popen(['python3', scanner_script], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n" +
      "        except Exception: pass\n" +
      "my_pid = os.getpid()\n" +
      "running_agents = set()\n" +
      "for cmdline_file in glob.glob('/proc/[0-9]*/cmdline'):\n" +
      "    try:\n" +
      "        parts = cmdline_file.split('/')\n" +
      "        if len(parts) >= 3 and parts[2].isdigit() and int(parts[2]) == my_pid: continue\n" +
      "        with open(cmdline_file, 'rb') as f:\n" +
      "            raw = f.read().split(b'\\x00')\n" +
      "            if not raw or not raw[0]: continue\n" +
      "            prog = os.path.basename(raw[0].decode('utf-8', 'ignore'))\n" +
      "            cmd = b' '.join(raw).decode('utf-8', 'ignore')\n" +
      "            if prog == 'claude' or 'claude --resume' in cmd:\n" +
      "                running_agents.add('Claude')\n" +
      "            elif prog in ['antigravity', 'agy_acp_server.real.par', 'localharness_external'] or 'antigravity-acp' in cmd:\n" +
      "                running_agents.add('Antigravity')\n" +
      "            elif prog == 'codex' or ('codex' in cmd and 'python' not in prog):\n" +
      "                running_agents.add('Codex')\n" +
      "    except Exception: pass\n" +
      "d = {}\n" +
      "if os.path.exists(hub_cache):\n" +
      "    try:\n" +
      "        with open(hub_cache, 'r', encoding='utf-8') as f:\n" +
      "            d = json.load(f)\n" +
      "    except Exception: pass\n" +
      "def format_reset_time(iso_str):\n" +
      "    if not iso_str: return ''\n" +
      "    try:\n" +
      "        clean_iso = str(iso_str).replace('Z', '+00:00')\n" +
      "        target_dt = datetime.datetime.fromisoformat(clean_iso)\n" +
      "        local_dt = target_dt.astimezone()\n" +
      "        now_dt = datetime.datetime.now(datetime.timezone.utc)\n" +
      "        diff = (target_dt - now_dt).total_seconds()\n" +
      "        exact = local_dt.strftime('%I:%M %p')\n" +
      "        if diff <= 0:\n" +
      "            cd = 'Resets now'\n" +
      "        else:\n" +
      "            minutes = int(diff // 60)\n" +
      "            hours = int(minutes // 60)\n" +
      "            days = int(hours // 24)\n" +
      "            if days > 0:\n" +
      "                rem_h = hours % 24\n" +
      "                cd = f'Resets in {days}d {rem_h}h'\n" +
      "            elif hours > 0:\n" +
      "                rem_m = minutes % 60\n" +
      "                cd = f'Resets in {hours}h {rem_m}m'\n" +
      "            else:\n" +
      "                cd = f'Resets in {max(1, minutes)}m'\n" +
      "        if cd and exact:\n" +
      "            return f'{cd} - {exact}'\n" +
      "        if cd:\n" +
      "            return cd\n" +
      "        if exact:\n" +
      "            return f'Resets {exact}'\n" +
      "        return ''\n" +
      "    except Exception: return ''\n" +
      "active_agent_counts = d.get('activeAgentCounts', {})\n" +
      "if not isinstance(active_agent_counts, dict):\n" +
      "    active_agent_counts = {'claude': 0, 'antigravity': 0, 'codex': 0}\n" +
      "count = sum(active_agent_counts.values())\n" +
      "states = d.get('agentStates', {})\n" +
      "if states.get('claude', {}).get('active'): running_agents.add('Claude')\n" +
      "if states.get('antigravity', {}).get('active'): running_agents.add('Antigravity')\n" +
      "if states.get('codex', {}).get('active'): running_agents.add('Codex')\n" +
      "if count == 0: count = len(running_agents)\n" +
      "order = ['Claude', 'Antigravity', 'Codex']\n" +
      "active_names = [a for a in order if a in running_agents]\n" +
      "summary = ' + '.join(active_names) + ' Active' if active_names else 'Idle'\n" +
      "claude_quota = 100\n" +
      "anti_quota = 100\n" +
      "for g in d.get('quotaGroups', []):\n" +
      "    g_name = g.get('name', '').lower()\n" +
      "    if 'claude' in g_name and 'gpt' not in g_name:\n" +
      "        for b in g.get('buckets', []):\n" +
      "            if b.get('window') in ['5h', 'session'] or '5' in str(b.get('id', '')):\n" +
      "                claude_quota = max(0, min(100, int(b.get('remainingPercent', 0))))\n" +
      "    elif 'gemini' in g_name or 'antigravity' in g_name:\n" +
      "        for b in g.get('buckets', []):\n" +
      "            if b.get('window') in ['5h', 'session'] or '5h' in str(b.get('id', '')):\n" +
      "                anti_quota = max(0, min(100, int(b.get('remainingPercent', 0))))\n" +
      "providers = d.get('providers', {})\n" +
      "quota_status = d.get('quotaStatus', {})\n" +
      "overviews = {}\n" +
      "for p_id, default_model in [('claude', 'Claude'), ('antigravity', 'Gemini'), ('codex', 'Codex')]:\n" +
      "    p_data = providers.get(p_id) or d.get(f'{p_id}Data') or {}\n" +
      "    st = quota_status.get(p_id) or {}\n" +
      "    model_name = p_data.get('currentModel') or default_model\n" +
      "    if not model_name or str(model_name).startswith('<'): model_name = default_model\n" +
      "    act_count = int(active_agent_counts.get(p_id, 0))\n" +
      "    state = st.get('state', 'ok')\n" +
      "    msg = st.get('message', '')\n" +
      "    q_groups = p_data.get('quotaGroups') or []\n" +
      "    if not q_groups:\n" +
      "        for g in d.get('quotaGroups', []):\n" +
      "            gn = g.get('name', '').lower()\n" +
      "            if p_id == 'claude' and ('claude' in gn and 'gpt' not in gn):\n" +
      "                q_groups.append(g)\n" +
      "            elif p_id == 'antigravity' and ('gemini' in gn or 'antigravity' in gn or 'argon' in gn):\n" +
      "                q_groups.append(g)\n" +
      "            elif p_id == 'codex' and ('codex' in gn or 'openai' in gn):\n" +
      "                q_groups.append(g)\n" +
      "    groups_list = []\n" +
      "    for g in q_groups:\n" +
      "        g_name = g.get('name', '')\n" +
      "        g_color = g.get('color', '')\n" +
      "        b_list = []\n" +
      "        for b in g.get('buckets', []):\n" +
      "            rem_pct = b.get('remainingPercent')\n" +
      "            if rem_pct is None:\n" +
      "                rem_frac = b.get('remainingFraction')\n" +
      "                rem_pct = round(rem_frac * 100) if rem_frac is not None else 100\n" +
      "            rem_pct = max(0, min(100, int(rem_pct)))\n" +
      "            used_pct = b.get('usedPercent')\n" +
      "            if used_pct is None: used_pct = 100 - rem_pct\n" +
      "            used_pct = max(0, min(100, int(used_pct)))\n" +
      "            raw_reset = b.get('resetTime') or b.get('resetsAt') or b.get('reset_time') or ''\n" +
      "            fmt_reset = format_reset_time(raw_reset)\n" +
      "            b_list.append({\n" +
      "                'label': b.get('label') or b.get('name') or 'Limit',\n" +
      "                'name': b.get('name') or b.get('label') or 'Limit',\n" +
      "                'remainingPercent': rem_pct,\n" +
      "                'usedPercent': used_pct,\n" +
      "                'burnRateText': b.get('burnRateText') or '',\n" +
      "                'paceMarker': b.get('paceMarker'),\n" +
      "                'paceAhead': bool(b.get('paceAhead', False)),\n" +
      "                'paceText': b.get('paceText') or b.get('forecastText') or '',\n" +
      "                'forecastText': b.get('forecastText') or '',\n" +
      "                'paceSeverity': b.get('paceSeverity') or 'ok',\n" +
      "                'resetText': fmt_reset,\n" +
      "                'color': b.get('color') or g_color\n" +
      "            })\n" +
      "        groups_list.append({\n" +
      "            'name': g_name,\n" +
      "            'color': g_color,\n" +
      "            'buckets': b_list\n" +
      "        })\n" +
      "    overviews[p_id] = {\n" +
      "        'model': model_name,\n" +
      "        'activeCount': act_count,\n" +
      "        'state': state,\n" +
      "        'message': msg,\n" +
      "        'quotaGroups': groups_list\n" +
      "    }\n" +
      "tool_usage = d.get('toolUsage', {})\n" +
      "if isinstance(tool_usage, dict):\n" +
      "    top_tools = [{'name': k, 'count': v} for k, v in sorted(tool_usage.items(), key=lambda item: item[1], reverse=True)[:6]]\n" +
      "elif isinstance(tool_usage, list):\n" +
      "    top_tools = [{'name': item.get('name'), 'count': item.get('count')} for item in tool_usage[:6]]\n" +
      "else: top_tools = []\n" +
      "today_tokens_by_agent = d.get('todayTokensByAgent')\n" +
      "if not isinstance(today_tokens_by_agent, dict):\n" +
      "    today_tokens_by_agent = {'claude': 0, 'antigravity': 0, 'codex': 0}\n" +
      "output = {\n" +
      "    'activeAgentCount': count,\n" +
      "    'activeSummary': summary,\n" +
      "    'claudeQuotaLeft': claude_quota,\n" +
      "    'antigravityQuotaLeft': anti_quota,\n" +
      "    'todayPrompts': int(d.get('todayPrompts', 0)),\n" +
      "    'todaySteps': int(d.get('todaySteps', 0)),\n" +
      "    'todayTotalTokens': int(d.get('todayTotalTokens', 0)),\n" +
      "    'totalPrompts': int(d.get('totalPrompts', 0)),\n" +
      "    'todayCacheHitRate': float(d.get('todayCacheHitRate', 0.0)),\n" +
      "    'todayCacheReadTokens': int(d.get('todayCacheReadTokens', 0)),\n" +
      "    'todayTokensByAgent': today_tokens_by_agent,\n" +
      "    'activeAgentCounts': active_agent_counts,\n" +
      "    'activeSessions': d.get('activeSessions', []),\n" +
      "    'claudeOverview': overviews['claude'],\n" +
      "    'antigravityOverview': overviews['antigravity'],\n" +
      "    'codexOverview': overviews['codex'],\n" +
      "    'topTools': top_tools\n" +
      "}\n" +
      "print(json.dumps(output))\n"
    ]

    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        pollProc.outBuf += chunk
      }
    }

    onStarted: {
      pollProc.outBuf = ""
    }

    onExited: function(code) {
      var text = pollProc.outBuf.trim()
      pollProc.outBuf = ""
      if (code !== 0 || !text) return

      try {
        var d = JSON.parse(text)
        if (typeof d.activeAgentCount === "number")
          root.activeAgentCount = d.activeAgentCount
        if (typeof d.activeSummary === "string")
          root.activeSummary = d.activeSummary
        if (typeof d.claudeQuotaLeft === "number")
          root.claudeQuotaLeft = d.claudeQuotaLeft
        if (typeof d.antigravityQuotaLeft === "number")
          root.antigravityQuotaLeft = d.antigravityQuotaLeft

        if (typeof d.todayPrompts === "number")
          root.todayPrompts = d.todayPrompts
        if (typeof d.todaySteps === "number")
          root.todaySteps = d.todaySteps
        if (typeof d.todayTotalTokens === "number")
          root.todayTotalTokens = d.todayTotalTokens
        if (typeof d.totalPrompts === "number")
          root.totalPrompts = d.totalPrompts
        if (typeof d.todayCacheHitRate === "number")
          root.todayCacheHitRate = d.todayCacheHitRate
        if (typeof d.todayCacheReadTokens === "number")
          root.todayCacheReadTokens = d.todayCacheReadTokens
        if (d.todayTokensByAgent)
          root.todayTokensByAgent = d.todayTokensByAgent
        if (d.activeAgentCounts)
          root.activeAgentCounts = d.activeAgentCounts
        if (Array.isArray(d.activeSessions))
          root.activeSessions = d.activeSessions
        if (d.claudeOverview)
          root.claudeOverview = d.claudeOverview
        if (d.antigravityOverview)
          root.antigravityOverview = d.antigravityOverview
        if (d.codexOverview)
          root.codexOverview = d.codexOverview
        if (Array.isArray(d.topTools))
          root.topTools = d.topTools
      } catch (e) {
        console.warn("AgentHubBridge: failed to parse JSON:", e)
      }
    }
  }

  Timer {
    interval: 5000
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  Component.onCompleted: root.refresh()
}
