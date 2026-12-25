"""Read-only SHA-256 inventory of protected trees. No hardware access."""
import argparse, hashlib, json, os, pathlib, time

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKSPACE = pathlib.Path(os.environ['ZU47DR_WORKSPACE']) if os.environ.get('ZU47DR_WORKSPACE') else ROOT.parents[1]
TREES = [WORKSPACE / '01_board_release',
         WORKSPACE / '02_project/rf_awg_eth_v1',
         WORKSPACE / '47DR-AWG-Scope']
# These four releases postdate the original inventory. Verify each against
# its own SHA256SUMS.txt; never exclude any other new directory.
EXCLUDE = {TREES[0] / name for name in ('v3_0_stream', 'v3_1_stream', 'v3_2_stream', 'v3_3_stream')}

def inventory():
    result = {}
    for tree in TREES:
        for directory, dirs, files in os.walk(tree, followlinks=False):
            dirs[:] = [d for d in dirs if pathlib.Path(directory, d) not in EXCLUDE]
            for name in files:
                p = pathlib.Path(directory, name)
                if p.is_symlink():
                    result[str(p)] = {'link': os.readlink(p)}
                    continue
                with p.open('rb') as f:
                    digest = hashlib.file_digest(f, 'sha256').hexdigest()
                result[str(p)] = {'size': p.stat().st_size, 'sha256': digest}
    return result

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('mode', choices=['before', 'verify'])
    args = parser.parse_args()
    before = ROOT / 'reports/baseline_before.json'
    current = inventory()
    if args.mode == 'before':
        if before.exists():
            raise SystemExit('Refusing to overwrite initial inventory')
        before.write_text(json.dumps(current, indent=2), encoding='utf-8')
        print(f'BASELINE_RECORDED files={len(current)}')
    else:
        old = json.loads(before.read_text(encoding='utf-8'))
        changes = [p for p in sorted(old.keys() | current.keys()) if old.get(p) != current.get(p)]
        report = {'files_before': len(old), 'files_after': len(current), 'changed': changes,
                  'pass': not changes, 'checked_unix': time.time()}
        (ROOT / 'reports/baseline_verification.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
        print(json.dumps(report))
        raise SystemExit(bool(changes))
