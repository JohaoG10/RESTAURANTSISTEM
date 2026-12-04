import html
import os
from pathlib import Path
import re
import subprocess
import sys

evidence = Path(sys.argv[1]).resolve()
run_url = f"https://github.com/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
ansi = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]|\x1b[()][A-Z]")
for log in sorted(evidence.glob("*.log")):
    stdout = ansi.sub("", log.read_text(encoding="utf-8"))
    lines = stdout.rstrip().splitlines()
    page = f"""<!doctype html>
<html lang="es"><meta charset="utf-8"><title>{html.escape(log.stem)}</title>
<style>
body {{ background:#101c2c;color:#e5eef9;margin:0;padding:32px;font:20px/1.36 monospace }}
header {{ color:#9fd3ff;font: bold 25px system-ui;margin-bottom:8px }}
small {{ color:#cadae9; font-size:14px }}
pre {{ white-space:pre-wrap; overflow-wrap:anywhere; margin:20px 0 0 }}
</style><header>Kubernetes · Argo Rollouts</header>
<small>{html.escape(run_url)} · {os.environ["GITHUB_SHA"][:12]}</small>
<pre>{html.escape(stdout.rstrip())}</pre></html>"""
    page_path = evidence / f"{log.stem}.html"
    page_path.write_text(page, encoding="utf-8")
    subprocess.run([
        "google-chrome", "--headless", "--no-sandbox", "--disable-dev-shm-usage",
        "--hide-scrollbars", f"--window-size=1460,{max(380, 182 + 29 * len(lines))}",
        f"--screenshot={log.with_suffix('.png')}", page_path.as_uri(),
    ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    page_path.unlink()
