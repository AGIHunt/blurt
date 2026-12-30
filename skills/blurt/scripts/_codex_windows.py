"""Discover the Windows desktop app's signed Codex CLI when it isn't on PATH."""
import logging
import time
from pathlib import Path

# A signature check may wait for the Windows trust service. Bound its cost during agent detection.
LOOKUP_TIMEOUT = 25
# A healthy CLI prints its version immediately, without signing in or opening a session.
VERSION_TIMEOUT = 5
_SIGNATURE_CHECK = r"""
$ErrorActionPreference = 'Stop'
$s = Get-AuthenticodeSignature -LiteralPath $env:BLURT_CODEX_CANDIDATE
if ($s.Status -ne 'Valid' -or !$s.SignerCertificate) { exit 1 }
$publisher = $s.SignerCertificate.GetNameInfo('SimpleName', $false)
if ($publisher -notin @('OpenAI OpCo, LLC', 'OpenAI, L.L.C.', 'OpenAI, Inc.')) { exit 1 }
exit 0
"""


def _candidates(root: Path):
    files = []
    for path in root.glob('*/codex.exe'):
        try:
            if path.is_file() and path.resolve() == path:
                files.append((path.stat().st_mtime_ns, path))
        except (OSError, RuntimeError) as error:
            logging.warning('[blurt] Cannot inspect Codex candidate %s: %s', path, error)
    return [path for _, path in sorted(files, reverse=True)]


def desktop_cli(env: dict, probe) -> str | None:
    env = {k.upper(): v for k, v in env.items()}
    local, windows = env.get('LOCALAPPDATA'), env.get('SYSTEMROOT')
    if not local or not windows or not Path(local).is_absolute() or not Path(windows).is_absolute():
        return None
    root = Path(local) / 'OpenAI' / 'Codex' / 'bin'
    shell = Path(windows) / 'System32' / 'WindowsPowerShell' / 'v1.0' / 'powershell.exe'
    command = [str(shell), '-NoProfile', '-NonInteractive', '-Command', _SIGNATURE_CHECK]
    # Windows PowerShell must load its own Security module even when launched by PowerShell 7.
    trust_env = {**env, 'PSMODULEPATH': str(shell.parent / 'Modules')}
    deadline = time.monotonic() + LOOKUP_TIMEOUT
    for candidate in _candidates(root):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        path = str(candidate)
        code, _, _ = probe(command, {**trust_env, 'BLURT_CODEX_CANDIDATE': path}, remaining)
        if code != 0:
            logging.warning('[blurt] Codex verification failed for %s (status %s)', path, code)
            continue
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        code, out, _ = probe([path, '--version'], env, min(VERSION_TIMEOUT, remaining))
        if code == 0 and out.strip().startswith('codex-cli '):
            return path
        logging.warning('[blurt] Codex version check failed for %s (status %s)', path, code)
    return None
