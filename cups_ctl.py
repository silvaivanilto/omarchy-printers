#!/usr/bin/env python3
"""CUPS helper for the omarchy-printers shell plugin.

Every command prints exactly one JSON object on stdout and exits 0 on success
or 1 on failure. Untrusted input is validated and bounded, and subprocesses are
always run from argv lists, never through a shell.
"""

import argparse
import heapq
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

try:
  import cups
except ImportError:
  cups = None


# ---------------------------------------------------------------------------
# Limits and vocabularies
# ---------------------------------------------------------------------------

MAX_PRINTERS = 50
MAX_JOBS = 100
MAX_DISCOVERED = 50
MAX_CHOICES = 64
MAX_STR_LEN = 200
MAX_URI_LEN = 512
MAX_JOB_ID = 2_147_483_647
MAX_PRINT_BYTES = 200 * 1024 * 1024

QUEUE_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,126}$")
OPTION_KEY_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
OPTION_VAL_RE = re.compile(r"^[A-Za-z0-9._:/+-]{1,128}$")

URI_SCHEMES = (
  "ipp://", "ipps://", "dnssd://", "usb://", "socket://", "http://", "https://",
  "lpd://", "smb://", "hp://", "hpfax://", "serial://", "parallel://",
)
# Bare backend names that `getDevices` lists without a real device behind them.
GENERIC_BACKENDS = {
  "beh", "cups-brf", "http", "https", "ipp", "ipps", "lpd", "parallel", "serial", "smb", "socket", "usb",
}
ERROR_POLICIES = {"stop-printer", "retry-job", "abort-job"}
# Server setting -> (value when enabled, value when disabled)
SERVER_SETTINGS = {
  "_share_printers": ("1", "0"),
  "_user_cancel_any": ("1", "0"),
  "WebInterface": ("Yes", "No"),
}

PRINTER_STATES = {3: "idle", 4: "printing", 5: "stopped"}
JOB_STATES = {3: "pending", 4: "held", 5: "processing", 6: "stopped", 7: "canceled", 8: "aborted", 9: "completed"}
ACTIVE_JOB_STATES = {3, 4, 5, 6}

BENIGN_REASONS = {"none", "paused", "connecting-to-device"}
ERROR_HINTS = ("error", "jam", "open", "offline", "stopped", "fault", "fail", "media-empty", "cover-open")
WARNING_HINTS = ("low", "empty", "almost", "warning", "report", "toner", "ink", "marker")

TEST_PAGES = (Path("/usr/share/cups/data/default-testpage.pdf"), Path("/usr/share/cups/data/testprint"))
COMMANDTOESCPX = Path("/usr/lib/cups/filter/commandtoescpx")
PRINTABLE_EXTENSIONS = {".pdf", ".png", ".jpg", ".jpeg", ".webp", ".txt", ".ps"}
RECENT_FILE_DIRS = ("Downloads", "Documents", "Documentos", "Desktop", "Área de trabalho")
RECENT_FILE_SCAN_LIMIT = 400

# Maintenance action -> (capability flag, CUPS command, job title)
MAINTENANCE = {
  "clean-heads": ("cleanHeads", "Clean all", "Clean Print Heads"),
  "nozzle-check": ("nozzleCheck", "PrintSelfTestPage", "Nozzle Check"),
  "print-alignment": ("printAlignment", "PrintAlignmentPage", "Head Alignment Page"),
  "set-alignment": ("setAlignment", "SetAlignment", "Set Head Alignment"),
  "report-levels": ("reportLevels", "ReportLevels", "Report Ink Levels"),
  "auto-configure": ("autoConfigure", "AutoConfigure", "Auto Configure Printer"),
}
HPLIP_TOOLS = {"clean-heads": "hp-clean", "print-alignment": "hp-align", "report-levels": "hp-levels"}


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

def clean_str(value, max_len=MAX_STR_LEN):
  if value is None:
    return ""
  text = re.sub(r"[\x00-\x1f\x7f]+", " ", str(value)).strip()
  return text[: max_len - 1] + "…" if len(text) > max_len else text


def str_list(value, max_items, max_len=80):
  """Normalizes an IPP value that may be a scalar or a list into clean strings."""
  items = value if isinstance(value, (list, tuple)) else [value]
  out = []
  for item in items:
    text = clean_str(item, max_len)
    if text and text.lower() != "none":
      out.append(text)
    if len(out) >= max_items:
      break
  return out


def to_int(value, default=0):
  try:
    return int(value)
  except (TypeError, ValueError):
    return default


def clamp(value, low, high, default):
  return max(low, min(high, to_int(value, default)))


def validate_printer_name(name):
  cleaned = str(name or "").strip()
  if not QUEUE_NAME_RE.match(cleaned):
    raise ValueError("Invalid printer queue name.")
  return cleaned


def validate_uri(uri):
  cleaned = str(uri or "").strip()
  if not cleaned or len(cleaned) > MAX_URI_LEN:
    raise ValueError("Invalid printer URI.")
  if re.search(r"[\x00-\x1f\x7f\s]", cleaned):
    raise ValueError("Printer URI must not contain whitespace or control characters.")
  if not cleaned.lower().startswith(URI_SCHEMES):
    raise ValueError("Unsupported printer URI scheme.")
  return cleaned


def validate_job_id(raw):
  jid = to_int(raw, 0)
  if not 0 < jid <= MAX_JOB_ID:
    raise ValueError("Invalid job id.")
  return jid


def parse_bool(raw):
  val = str(raw or "").strip().lower()
  if val in ("1", "true", "yes", "on"):
    return True
  if val in ("0", "false", "no", "off"):
    return False
  raise ValueError("Expected true or false.")


def sanitize_queue_name(raw):
  text = re.sub(r"[^A-Za-z0-9._-]+", "-", str(raw or "").strip())
  text = re.sub(r"-{2,}", "-", text).strip(".-_")
  if not text or not text[0].isalnum():
    text = "Printer-" + text
  return text[:64]


def run_cmd(argv, timeout=15):
  try:
    proc = subprocess.run(
      argv, check=False, capture_output=True, text=True, timeout=timeout, env={**os.environ, "LC_ALL": "C"},
    )
  except (OSError, subprocess.TimeoutExpired) as exc:
    return 1, "", clean_str(exc, 300)
  return proc.returncode, proc.stdout, proc.stderr


def require(ok, message):
  if not ok:
    raise RuntimeError(message)


def connect():
  require(cups is not None, "python-pycups is not installed.")
  return cups.Connection()


def submit_job(conn, printer, payload, title, document_format):
  """Prints raw bytes through a short-lived temporary file."""
  with tempfile.NamedTemporaryFile(prefix="omarchy-printers-", delete=True) as tmp:
    tmp.write(payload)
    tmp.flush()
    return int(conn.printFile(printer, tmp.name, title, {"document-format": document_format}) or 0)


# ---------------------------------------------------------------------------
# Status
# ---------------------------------------------------------------------------

def job_record(jid, attrs):
  state = to_int(attrs.get("job-state"), 0)
  copies = to_int(attrs.get("copies"), 1)
  return {
    "id": int(jid),
    "title": clean_str(attrs.get("job-name"), 140),
    "printer": clean_str(str(attrs.get("job-printer-uri") or "").rstrip("/").rsplit("/", 1)[-1], 128),
    "stateKey": JOB_STATES.get(state, "unknown"),
    "copies": copies if 1 <= copies <= 9999 else 1,
    "sizeKb": max(0, to_int(attrs.get("job-k-octets"))),
    "createdAt": max(0, to_int(attrs.get("time-at-creation"))),
    "completedAt": max(0, to_int(attrs.get("time-at-completed"))),
    "isActive": state in ACTIVE_JOB_STATES,
    "canHold": state in (3, 5),
    "canRelease": state == 4,
    "canRestart": state in (6, 7, 8, 9),
  }


def fetch_jobs(conn, which, limit):
  raw = conn.getJobs(which_jobs=which, my_jobs=False)
  records = []
  for jid in sorted(raw, reverse=True)[:limit]:
    try:
      attrs = conn.getJobAttributes(jid)
    except Exception:
      attrs = raw.get(jid) or {}
    records.append(job_record(jid, attrs))
  return records


def classify_reasons(reasons, state):
  cleaned = str_list(reasons, 10)
  has_error = state == 5
  has_warning = False
  for reason in cleaned:
    low = reason.lower()
    if low in BENIGN_REASONS:
      continue
    if low.endswith("-error") or any(h in low for h in ERROR_HINTS):
      has_error = True
    elif low.endswith("-warning") or any(h in low for h in WARNING_HINTS):
      has_warning = True
  return cleaned, has_error, has_warning


def extract_markers(attrs):
  names, levels = attrs.get("marker-names"), attrs.get("marker-levels")
  if not isinstance(names, (list, tuple)) or not isinstance(levels, (list, tuple)):
    return []
  colors = attrs.get("marker-colors") if isinstance(attrs.get("marker-colors"), (list, tuple)) else []
  types = attrs.get("marker-types") if isinstance(attrs.get("marker-types"), (list, tuple)) else []
  markers = []
  for idx in range(min(len(names), len(levels), 12)):
    level = to_int(levels[idx], -1)
    color = clean_str(colors[idx], 32) if idx < len(colors) else ""
    markers.append({
      "name": clean_str(names[idx], 64) or f"Marker {idx + 1}",
      "level": level if -3 <= level <= 100 else -1,
      "color": color if re.match(r"^#[0-9A-Fa-f]{6}$", color) else "",
      "type": clean_str(types[idx], 40) if idx < len(types) else "",
    })
  return markers


def ppd_options(printer):
  """Parses `lpoptions -l`. Slow on network printers, so only full refreshes call it."""
  rc, out, _ = run_cmd(["lpoptions", "-p", printer, "-l"], timeout=5)
  if rc != 0:
    return {}
  parsed = {}
  for line in out.splitlines():
    left, sep, right = line.partition(":")
    if not sep:
      continue
    key, _, label = left.partition("/")
    key = clean_str(key, 64)
    if not OPTION_KEY_RE.match(key):
      continue
    choices, current = [], ""
    for token in right.split()[:MAX_CHOICES]:
      value = clean_str(token.lstrip("*"), 128)
      if not value:
        continue
      choices.append(value)
      if token.startswith("*"):
        current = value
    if choices:
      parsed[key] = {"key": key, "label": clean_str(label or key, 80), "current": current or choices[0], "choices": choices}
  return parsed


def printer_options(printer, attrs):
  """Picks paper size, color, quality and duplex from the PPD, falling back to IPP attributes."""
  ppd = ppd_options(printer)
  slots = {
    "paperSize": (("PageSize", "MediaSize"), "media"),
    "colorMode": (("Ink", "ColorModel", "CNColorMode", "BRMonoColor"), "print-color-mode"),
    "quality": (("MediaType", "cupsPrintQuality", "PrintQuality", "Resolution"), "print-quality"),
    "duplex": (("Duplex", "EFDuplex", "JCLDuplex"), "sides"),
  }
  result = {}
  for slot, (ppd_keys, ipp_key) in slots.items():
    found = next((ppd[k] for k in ppd_keys if k in ppd), None)
    if found is None:
      choices = str_list(attrs.get(f"{ipp_key}-supported"), MAX_CHOICES, 128)
      if choices:
        current = clean_str(attrs.get(f"{ipp_key}-default"), 128)
        found = {"key": ipp_key, "label": slot, "current": current if current in choices else choices[0], "choices": choices}
    if found:
      result[slot] = found
  return result


def maintenance_caps(attrs, info):
  """Detects which hardware maintenance commands the printer's driver accepts."""
  def attr(key, max_len=160):
    return clean_str(attrs.get(key, info.get(key, "")), max_len).lower()

  formats = {f.lower() for f in str_list(attrs.get("document-format-supported"), MAX_CHOICES)}
  identity = " ".join((attr("printer-make-and-model"), attr("device-uri", MAX_URI_LEN), attr("printer-info")))
  caps = {"backend": "none", **{cap: False for cap, _, _ in MAINTENANCE.values()}}

  if "application/vnd.cups-command" in formats:
    commands = {c.lower() for c in str_list(attrs.get("printer-commands"), MAX_CHOICES)}
    supported = {cap: command.split()[0].lower() in commands for cap, command, _ in MAINTENANCE.values()}
    if any(supported.values()):
      return {"backend": "cups-command", **supported}

  raw_ok = "application/vnd.cups-raw" in formats or "application/octet-stream" in formats
  if re.search(r"epson|escpr|esc/p", identity) and raw_ok and os.access(COMMANDTOESCPX, os.X_OK):
    return {"backend": "escpx-raw", **{cap: cap != "autoConfigure" for cap in caps if cap != "backend"}}

  if re.search(r"\bhp\b|hewlett|hplip", identity) or identity.startswith("hp:"):
    tools = {MAINTENANCE[action][0]: shutil.which(tool) is not None for action, tool in HPLIP_TOOLS.items()}
    if any(tools.values()):
      return {**caps, "backend": "hplip", **tools}

  return caps


def printer_record(conn, name, info, default_printer, job_counts, with_options):
  try:
    attrs = conn.getPrinterAttributes(name)
  except Exception:
    attrs = {}

  def attr(key, max_len=140, fallback=""):
    return clean_str(attrs.get(key, info.get(key, fallback)), max_len)

  state = to_int(attrs.get("printer-state", info.get("printer-state")), 0)
  reasons, has_error, has_warning = classify_reasons(
    attrs.get("printer-state-reasons", info.get("printer-state-reasons")), state,
  )
  accepting = bool(attrs.get("printer-is-accepting-jobs", True))
  policy = attr("printer-error-policy", 40)
  return {
    "name": clean_str(name, 128),
    "info": attr("printer-info", fallback=name) or clean_str(name, 128),
    "location": attr("printer-location"),
    "makeModel": attr("printer-make-and-model", 160),
    "isDefault": name == default_printer,
    "stateKey": PRINTER_STATES.get(state, "unknown"),
    "stateMessage": attr("printer-state-message", MAX_STR_LEN),
    "stateReasons": reasons,
    "hasError": has_error,
    "hasWarning": has_warning or not accepting,
    "acceptingJobs": accepting,
    "shared": bool(attrs.get("printer-is-shared", info.get("printer-is-shared", False))),
    "errorPolicy": policy if policy in ERROR_POLICIES else "stop-printer",
    "activeJobCount": job_counts.get(name, 0),
    "markers": extract_markers(attrs),
    "options": printer_options(name, attrs) if with_options else {},
    "maintenance": maintenance_caps(attrs, info),
  }


def server_settings(conn):
  try:
    raw = conn.adminGetServerSettings() if conn else {}
  except Exception:
    raw = {}

  def flag(key, default):
    val = str(raw.get(key, "")).strip().lower()
    return True if val in ("1", "yes", "true", "on") else False if val in ("0", "no", "false", "off") else default

  return {
    "sharePrinters": flag("_share_printers", False),
    "userCancelAny": flag("_user_cancel_any", False),
    "webInterface": flag("WebInterface", True),
  }


def cmd_status(args):
  base = {
    "systemConfigInstalled": shutil.which("system-config-printer") is not None,
    "statusOnly": args.status_only,
  }
  try:
    conn = connect()
    # Reading server settings authenticates the connection, which lets CUPS
    # return private job attributes such as the job title.
    settings = server_settings(conn)
    raw_printers = conn.getPrinters()
    default_printer = clean_str(conn.getDefault() or "", 128)
    jobs = fetch_jobs(conn, "not-completed", MAX_JOBS)
    completed = fetch_jobs(conn, "completed", clamp(args.max_history, 5, 50, 20))
  except Exception:
    if cups is None:
      raise
    # cupsd is not reachable.
    return {**base, "cupsRunning": False, "defaultPrinter": "", "printers": [], "jobs": [],
            "completedJobs": [], "serverSettings": server_settings(None)}

  job_counts = {}
  for job in jobs:
    if job["printer"]:
      job_counts[job["printer"]] = job_counts.get(job["printer"], 0) + 1

  names = sorted(raw_printers, key=lambda n: (n != default_printer, n.lower()))[:MAX_PRINTERS]
  printers = [
    printer_record(conn, name, raw_printers.get(name) or {}, default_printer, job_counts, not args.status_only)
    for name in names
  ]
  return {**base, "cupsRunning": True, "defaultPrinter": default_printer, "printers": printers, "jobs": jobs,
          "completedJobs": completed, "serverSettings": settings}


# ---------------------------------------------------------------------------
# Discovery and files
# ---------------------------------------------------------------------------

def uri_priority(uri):
  for rank, scheme in enumerate(("ipps://", "ipp://", "usb://", "dnssd://", "socket://")):
    if uri.lower().startswith(scheme):
      return rank
  return 5


def is_driverless(uri, dev):
  if uri.lower().startswith(("ipps://", "ipp://")):
    return True
  if "driverless" in str(dev.get("device-info", "")).lower():
    return True
  device_id = str(dev.get("device-id", "")).upper()
  return any(tok in device_id for tok in ("PWGRASTER", "URF", "APPLERASTER", "PDF"))


def cmd_discover(args):
  conn = connect()
  existing = conn.getPrinters()
  existing_uris = {str(p.get("device-uri", "")).strip() for p in existing.values()}
  raw_devices = conn.getDevices(timeout=clamp(args.timeout, 1, 10, 4))

  # One entry per physical printer, preferring installed and then driverless URIs.
  grouped = {}
  for uri, dev in raw_devices.items():
    uri = clean_str(uri, MAX_URI_LEN)
    if uri.lower() in GENERIC_BACKENDS or not uri.lower().startswith(URI_SCHEMES):
      continue
    info = clean_str(dev.get("device-info"), 140)
    model = clean_str(dev.get("device-make-and-model"), 160)
    dev_class = clean_str(dev.get("device-class") or "network", 32)
    title = re.sub(r"\s*\(driverless\)\s*$", "", info, flags=re.IGNORECASE).strip() or model or uri
    candidate = {
      "uri": uri,
      "info": title,
      "makeModel": model if model.lower() != "unknown" else title,
      "deviceClass": dev_class,
      "driverless": is_driverless(uri, dev),
      "alreadyConfigured": uri in existing_uris,
      "suggestedName": sanitize_queue_name(title),
    }
    rank = (not candidate["alreadyConfigured"], uri_priority(uri))
    key = (dev_class.lower(), title.lower())
    if key not in grouped or rank < grouped[key][0]:
      grouped[key] = (rank, candidate)

  devices = []
  for rank, item in sorted(grouped.values(), key=lambda g: (not g[0][0], g[0][1], g[1]["info"].lower())):
    name = item["suggestedName"]
    if not item["alreadyConfigured"] and name in existing:
      suffix = 2
      while f"{name}-{suffix}" in existing and suffix < 99:
        suffix += 1
      item["suggestedName"] = f"{name}-{suffix}"
    devices.append(item)
    if len(devices) >= MAX_DISCOVERED:
      break
  return {"devices": devices}


def cmd_recent_files(args):
  """Lists the newest printable files in the usual document folders (one level deep, no symlinks)."""
  limit = clamp(args.limit, 1, 20, 10)
  heap, seen_dirs, scanned = [], set(), 0
  for base in (Path.home() / d for d in RECENT_FILE_DIRS):
    resolved = base.resolve()
    if not resolved.is_dir() or resolved in seen_dirs:
      continue
    seen_dirs.add(resolved)
    for root, dirs, files in os.walk(resolved):
      top = Path(root) == resolved
      dirs[:] = [d for d in dirs if not d.startswith(".") and not os.path.islink(os.path.join(root, d))][:20] if top else []
      for fname in files:
        if scanned >= RECENT_FILE_SCAN_LIMIT:
          break
        scanned += 1
        full = os.path.join(root, fname)
        if fname.startswith(".") or Path(fname).suffix.lower() not in PRINTABLE_EXTENSIONS or os.path.islink(full):
          continue
        try:
          st = os.stat(full)
        except OSError:
          continue
        if not 0 < st.st_size <= MAX_PRINT_BYTES:
          continue
        entry = (int(st.st_mtime), scanned, {
          "name": clean_str(fname, 120),
          "path": full,
          "folder": clean_str(base.name, 48),
          "sizeKb": max(1, (st.st_size + 1023) // 1024),
        })
        (heapq.heappush if len(heap) < limit else heapq.heappushpop)(heap, entry)
  return {"files": [entry[2] for entry in sorted(heap, reverse=True)]}


# ---------------------------------------------------------------------------
# Printer, job and server actions
# ---------------------------------------------------------------------------

def print_test_page(conn, printer):
  page = next((p for p in TEST_PAGES if p.is_file()), None)
  job_id = conn.printFile(printer, str(page), "Test Page", {}) if page else conn.printTestPage(printer)
  return {"jobId": int(job_id or 0)}


PRINTER_ACTIONS = {
  "set-default": lambda conn, p, a: conn.setDefault(p),
  "enable": lambda conn, p, a: conn.enablePrinter(p),
  "disable": lambda conn, p, a: conn.disablePrinter(p),
  "accept": lambda conn, p, a: conn.acceptJobs(p),
  "reject": lambda conn, p, a: conn.rejectJobs(p),
  "delete-printer": lambda conn, p, a: conn.deletePrinter(p),
  "set-shared": lambda conn, p, a: conn.setPrinterShared(p, parse_bool(a.value)),
  "test-page": lambda conn, p, a: print_test_page(conn, p),
}

JOB_ACTIONS = {
  "cancel-job": lambda conn, j, a: conn.cancelJob(j),
  "hold-job": lambda conn, j, a: conn.setJobHoldUntil(j, "indefinite"),
  "release-job": lambda conn, j, a: conn.setJobHoldUntil(j, "no-hold"),
  "restart-job": lambda conn, j, a: conn.restartJob(j),
  "move-job": lambda conn, j, a: conn.moveJob(job_id=j, printer_uri=f"ipp://localhost/printers/{a.dest}"),
}


def cmd_printer_action(args):
  printer = validate_printer_name(args.printer)
  result = PRINTER_ACTIONS[args.command](connect(), printer, args)
  return {"printer": printer, **(result or {})}


def cmd_job_action(args):
  jid = validate_job_id(args.job_id)
  if args.command == "move-job":
    args.dest = validate_printer_name(args.dest)
  JOB_ACTIONS[args.command](connect(), jid, args)
  return {"jobId": jid}


def cmd_cancel_all(args):
  conn = connect()
  names = [validate_printer_name(args.printer)] if args.printer else list(conn.getPrinters())
  for name in names:
    conn.cancelAllJobs(name)
  return {"printer": args.printer}


def cmd_print_file(args):
  printer = validate_printer_name(args.printer)
  path = Path(os.path.expanduser(str(args.path or "").strip())).resolve()
  require(path.is_file(), "File not found.")
  require(os.access(path, os.R_OK), "File is not readable.")
  copies = clamp(args.copies, 1, 99, 1)
  options = {"copies": str(copies)} if copies > 1 else {}
  job_id = connect().printFile(printer, str(path), clean_str(path.name, 140) or "Document", options)
  return {"printer": printer, "jobId": int(job_id or 0)}


def cmd_set_option(args):
  printer = validate_printer_name(args.printer)
  key, value = str(args.key).strip(), str(args.value).strip()
  if not OPTION_KEY_RE.match(key) or not OPTION_VAL_RE.match(value):
    raise ValueError("Invalid printer option.")
  rc, _, err = run_cmd(["lpadmin", "-p", printer, "-o", f"{key}-default={value}"], timeout=10)
  require(rc == 0, clean_str(err) or "lpadmin could not save the option.")
  return {"printer": printer, "key": key, "value": value}


def cmd_update_printer(args):
  printer = validate_printer_name(args.printer)
  if args.error_policy is not None and args.error_policy not in ERROR_POLICIES:
    raise ValueError("Unsupported error policy.")
  conn = connect()
  if args.info is not None:
    conn.setPrinterInfo(printer, clean_str(args.info, 140))
  if args.location is not None:
    conn.setPrinterLocation(printer, clean_str(args.location, 140))
  if args.error_policy is not None:
    conn.setPrinterErrorPolicy(printer, args.error_policy)
  return {"printer": printer}


def best_ppd(conn, make_model):
  query = clean_str(make_model, 120)
  if not query:
    return ""
  try:
    ppds = conn.getPPDs(ppd_make_and_model=query)
    if ppds:
      return sorted(ppds)[0]
    tokens = [t.lower() for t in query.split()[:2]]
    for ppd_name, meta in conn.getPPDs(ppd_make=query.split()[0]).items():
      if all(t in str(meta.get("ppd-make-and-model", "")).lower() for t in tokens):
        return ppd_name
  except Exception:
    pass
  return ""


def cmd_add_printer(args):
  name = validate_printer_name(args.name)
  uri = validate_uri(args.uri)
  info = clean_str(args.info or name, 140)
  conn = connect()
  driverless = args.driverless or uri.lower().startswith(("ipp://", "ipps://"))
  ppd = "" if driverless else best_ppd(conn, args.make_model or info)
  if ppd:
    conn.addPrinter(name, device=uri, ppdname=ppd, info=info)
  else:
    rc, _, err = run_cmd(["lpadmin", "-p", name, "-E", "-v", uri, "-m", "everywhere", "-D", info], timeout=20)
    if rc != 0:
      require(not driverless, clean_str(err) or "lpadmin could not configure the IPP Everywhere printer.")
      conn.addPrinter(name, device=uri, info=info)
  conn.enablePrinter(name)
  conn.acceptJobs(name)
  if args.set_default:
    conn.setDefault(name)
  return {"printer": name}


def cmd_server_setting(args):
  if args.key not in SERVER_SETTINGS:
    raise ValueError("Unsupported server setting key.")
  on_value, off_value = SERVER_SETTINGS[args.key]
  enabled = parse_bool(args.value)
  conn = connect()
  settings = conn.adminGetServerSettings()
  settings[args.key] = on_value if enabled else off_value
  conn.adminSetServerSettings(settings)
  return {"key": args.key, "value": enabled}


def cmd_cups_service(args):
  systemctl = shutil.which("systemctl")
  require(systemctl, "systemctl not found.")
  pkexec = shutil.which("pkexec")
  verb = args.command.split("-")[0]
  rc, _, err = run_cmd(([pkexec] if pkexec else []) + [systemctl, verb, "cups.service"], timeout=30)
  require(rc == 0, clean_str(err) or "Failed to control cups.service.")
  return {}


# ---------------------------------------------------------------------------
# Maintenance
# ---------------------------------------------------------------------------

def escpx_payload(conn, printer, command_payload):
  """Turns a CUPS command file into raw ESC/P-R bytes with the Epson filter."""
  ppd_path = conn.getPPD(printer)
  try:
    proc = subprocess.run(
      [str(COMMANDTOESCPX), "1", cups.getUser() or "user", "Maintenance", "1", ""],
      input=command_payload, capture_output=True, timeout=10, check=False,
      env={**os.environ, "PPD": ppd_path, "LC_ALL": "C"},
    )
  finally:
    if ppd_path and os.path.exists(ppd_path):
      os.unlink(ppd_path)
  require(proc.returncode == 0 and proc.stdout,
          clean_str(proc.stderr.decode("utf-8", errors="replace")) or "Failed to generate the ESC/P-R command.")
  return proc.stdout


def cmd_maintenance(args):
  printer = validate_printer_name(args.printer)
  cap, command, title = MAINTENANCE[args.action]
  if args.action == "set-alignment":
    if not (1 <= args.align_pass <= 4 and 1 <= args.align_value <= 15):
      raise ValueError("Alignment pass must be 1-4 and value 1-15.")
    command = f"{command} {args.align_pass} {args.align_value}"
  elif args.action == "print-alignment":
    if not 0 <= args.align_pass <= 4:
      raise ValueError("Alignment pass must be between 0 and 4.")
    if args.align_pass:
      command = f"{command} {args.align_pass}"

  conn = connect()
  printers = conn.getPrinters()
  require(printer in printers, "Printer not found.")
  caps = maintenance_caps(conn.getPrinterAttributes(printer), printers[printer] or {})
  require(caps[cap], "This printer driver does not support the requested maintenance command.")
  result = {"printer": printer, "backend": caps["backend"], "maintenanceAction": args.action}

  if caps["backend"] == "hplip":
    argv = [HPLIP_TOOLS[args.action], "-p", printer] + ([] if args.action == "report-levels" else ["-n"])
    if args.dry_run:
      return {**result, "dryRun": True}
    rc, _, err = run_cmd(argv, timeout=30)
    require(rc == 0, clean_str(err) or "HPLIP maintenance command failed.")
    return result

  payload = f"#CUPS-COMMAND\n{command}\n".encode("ascii")
  document_format = "application/vnd.cups-command"
  if caps["backend"] == "escpx-raw":
    payload = escpx_payload(conn, printer, payload)
    document_format = "application/vnd.cups-raw"
  if args.dry_run:
    return {**result, "dryRun": True, "bytes": len(payload)}
  return {**result, "jobId": submit_job(conn, printer, payload, title, document_format)}


# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------

def build_parser():
  parser = argparse.ArgumentParser(prog="cups_ctl.py")
  sub = parser.add_subparsers(dest="command", required=True)

  def add(name, handler, *arguments):
    p = sub.add_parser(name)
    for flags, kwargs in arguments:
      p.add_argument(*flags, **kwargs)
    p.set_defaults(handler=handler)

  printer = (("printer",), {})
  job_id = (("job_id",), {})

  add("status", cmd_status,
      (("--max-history",), {"type": int, "default": 20}),
      (("--status-only",), {"action": "store_true"}))
  add("discover", cmd_discover, (("--timeout",), {"type": int, "default": 4}))
  add("recent-files", cmd_recent_files, (("--limit",), {"type": int, "default": 10}))

  for name in PRINTER_ACTIONS:
    extra = [(("value",), {})] if name == "set-shared" else []
    add(name, cmd_printer_action, printer, *extra)
  for name in JOB_ACTIONS:
    extra = [(("dest",), {})] if name == "move-job" else []
    add(name, cmd_job_action, job_id, *extra)

  add("cancel-all", cmd_cancel_all, (("printer",), {"nargs": "?", "default": ""}))
  add("print-file", cmd_print_file, printer, (("path",), {}), (("--copies",), {"type": int, "default": 1}))
  add("set-option", cmd_set_option, printer, (("key",), {}), (("value",), {}))
  add("update-printer", cmd_update_printer, printer,
      (("--info",), {"default": None}),
      (("--location",), {"default": None}),
      (("--error-policy",), {"default": None}))
  add("add-printer", cmd_add_printer, (("name",), {}), (("uri",), {}),
      (("--info",), {"default": ""}),
      (("--make-model",), {"default": ""}),
      (("--driverless",), {"action": "store_true"}),
      (("--set-default",), {"action": "store_true"}))
  add("set-server-setting", cmd_server_setting, (("key",), {}), (("value",), {}))
  add("maintenance", cmd_maintenance, printer,
      (("action",), {"choices": sorted(MAINTENANCE)}),
      (("--align-pass",), {"type": int, "default": 0}),
      (("--align-value",), {"type": int, "default": 0}),
      (("--dry-run",), {"action": "store_true"}))
  add("start-cups", cmd_cups_service)
  add("restart-cups", cmd_cups_service)
  return parser


def emit(payload, exit_code=0):
  sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
  sys.exit(exit_code)


def main():
  args = build_parser().parse_args()
  try:
    result = args.handler(args) or {}
  except Exception as exc:
    emit({"ok": False, "action": args.command, "error": clean_str(exc)}, 1)
  emit({"ok": True, "action": args.command, **result})


if __name__ == "__main__":
  main()
