#!/usr/bin/env bash
# Bash on Linux. Use .NET 10 if installed, otherwise fetch the official SDK
# into the new run directory on Linux x64. No sudo, profile edits or posting.
set -euo pipefail
umask 077
case "${1:-}" in ""|--replay-only) ;; *) echo "Usage: bash DriftCheck-Run.sh [--replay-only]" >&2; exit 2;; esac
for tool in curl tar python3 sha256sum; do command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }; done
base=$(mktemp -d "$PWD/DriftCheck-run-XXXXXXXX")
echo "Your results will be in $base"
cd "$base"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 UseSharedCompilation=false MSBUILDDISABLENODEREUSE=1
export DOTNET_PROCESSOR_COUNT="${DOTNET_PROCESSOR_COUNT:-2}"
unset BYTEX_LIVE_VENUE_TESTS
commit=3b96e00381edf0e5721344fbba305d6635e76bb6
download() { curl --proto '=https' --proto-redir '=https' --retry 2 --max-time 600 -fsSL "$1" -o "$2"; }
echo "Downloading the pinned GitHub source and checking its digest."
download "https://codeload.github.com/RafalW3bCraft/bytex/tar.gz/$commit" source.tgz
echo "fc0528cea64bd02ef98d18564899f89b471097e50bacffe0aa2a23b7d2c9f4b6  source.tgz" | sha256sum -c -
tar xzf source.tgz
cd "bytex-$commit"
if ! dotnet --version 2>/dev/null | grep -q '^10\.'; then
    if [[ $(uname -sm) != "Linux x86_64" ]]; then echo 'Install .NET SDK 10 and retry.' >&2; exit 1; fi
    echo "Downloading Microsoft .NET 10.0.405 for this run only (243 MB)."
    download 'https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.405/dotnet-sdk-10.0.405-linux-x64.tar.gz' "$base/sdk.tgz"
    echo "04194d97c08e371b9a91fa0617ad23dc6b228d3f7c776201c01af1433d569f95f3f30c88c6617c3bbc70f54eb8b4c4333a8b02bdb3ec80fb684dce54e2a37da5  $base/sdk.tgz" | sha512sum -c -
    mkdir "$base/sdk"
    tar xzf "$base/sdk.tgz" -C "$base/sdk"
    export DOTNET_ROOT="$base/sdk" PATH="$base/sdk:$PATH"
fi
{
    echo "DriftCheck $commit"
    date -u
    uname -sm
    if [[ -f /etc/os-release ]]; then grep '^PRETTY_NAME=' /etc/os-release; fi
    dotnet --version
} | tee "$base/summary.txt"
echo 'Building Bytex. The first build can take several minutes.'
dotnet build -c Release -m:1 | tee "$base/build.log"
dotnet run --project examples/Bytex.Examples -c Release --no-build -- backtest-ema-cross > "$base/ema.log" 2>&1 || { tail -20 "$base/ema.log"; exit 1; }
tail -9 "$base/ema.log" | tee -a "$base/summary.txt"
d=examples/community/rafalw3bcraft-driftcheck
out=artifacts/driftcheck
dotnet test "$d/tests" -c Release -m:1 | tee "$base/tests.log"
grep -E 'Passed!|Passed:|Total tests:' "$base/tests.log" >> "$base/summary.txt" || true
dotnet run --project examples/Bytex.Examples -c Release --no-build -- write-sample-catalog "$out/catalog" 5000
sed 's/"concentrationCap": 0.25/"concentrationCap": 1.0/' "$d/backtest.json" > "$out/control.json"
for run in reports control; do
    config="$d/backtest.json"
    if [[ $run == control ]]; then config="$out/control.json"; fi
    dotnet run --project src/Bytex.Cli -c Release --no-build -- --plugins "$d/bin/Release/net10.0" backtest --config "$config" --output "$out/$run" > "$base/$run.log" 2>&1 || { tail -20 "$base/$run.log"; exit 1; }
done
python3 - <<'PY' | tee -a "$base/summary.txt"
"""Run from the root of the Bytex checkout after reproducing the README commands."""
import json
from decimal import Decimal as D
from pathlib import Path

submitted = Path('examples/community/rafalw3bcraft-driftcheck/result.json')
output = Path('artifacts/driftcheck')


def load(path):
    data = json.loads(path.read_text(), parse_float=D)
    for k in ('runStarted', 'runFinished', 'elapsedSeconds'):
        data.pop(k)
    return data


def check(run, bars, fills, pnl):
    data = load(output / run / 'driftcheck/result.json')
    assert data['iterations'] == bars and not data['faultedStrategies']
    assert len(data['fills']) == fills
    assert data['trades']['openPositions'] == 0
    qty = fees = gross = D(0)
    for f in data['fills']:
        assert f['side'] in ('buy', 'sell')
        delta = D(f['lastQty']) * (1 if f['side'] == 'buy' else -1)
        qty += delta
        gross -= delta * D(f['lastPx'])
        cost, unit = f['commission'].split()
        assert unit == 'USDT'
        fees += D(cost)
        assert 0 <= qty <= D('0.01')
    stats = next(s for s in data['currencies'] if s['currency'] == 'USDT')
    assert qty == 0 and fees == stats['totalCommissions']
    assert stats['totalPnl'] == gross - fees == D(pnl)
    assert stats['endingBalance'] == 10000 + D(pnl)
    print(f'{run}: {fills} fills, net {pnl} USDT, ending equity {stats["endingBalance"]} USDT')
    return data


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Run without Python optimization to keep assertions active.')
    primary = check('reports', 5000, 122, '-41.007134')
    assert primary == load(submitted), 'Submitted and replayed results differ beyond run timing'
    check('control', 5000, 124, '-43.2211183')
    if (output / 'nov-backtest').exists() or (output / 'nov-control').exists():
        check('nov-backtest', 43200, 246, '-212.6486616')
        check('nov-control', 43200, 774, '-545.5834492')
    else:
        print('Historical runs were not supplied. Checked the two synthetic runs only.')
PY
status=0
if [[ ${1:-} == --replay-only ]]; then
    echo "Venue probes skipped by request." | tee -a "$base/summary.txt"
else
    echo "Running public market-data checks. These may take 10 minutes or longer. No orders or exchange credentials are used."
    BYTEX_LIVE_VENUE_TESTS=1 dotnet test tests/Bytex.Adapters.Tests -c Release --no-build -m:1 --filter 'FullyQualifiedName~Live' --logger 'trx;LogFileName=live.trx' --results-directory "$base" > "$base/venues.log" 2>&1 || status=$?
    python3 - "$base" <<'PY' | tee -a "$base/summary.txt"
from pathlib import Path
from collections import Counter, defaultdict
import re, sys
import xml.etree.ElementTree as ET

folder = Path(sys.argv[1])
def sanitize(s):
    return s.replace(str(folder), "<run>").replace(str(Path.home()) + "/", "~/")
counts = defaultdict(Counter)
trx = folder / 'live.trx'
if trx.exists():
    for case in ET.parse(trx).findall('.//{*}UnitTestResult'):
        name = case.get('testName', '')
        key = re.search(r'family: "([^"]+)"', name)
        market = key[1] if key and '.Tests.Live.' in name else 'Other filter matches'
        counts[market][case.get('outcome')] += 1
    for market, data in sorted(counts.items()):
        print(market, ', '.join(f'{v} {k}' for k, v in sorted(data.items())))
else:
    print('No TRX results were produced. See the venue log for the startup error.')
log = sanitize((folder / 'venues.log').read_text(errors='replace'))
(folder / "venue-report.txt").write_text(log)
PY
    tail -4 "$base/venue-report.txt" | tee -a "$base/summary.txt"
    echo "Venue check exit code $status. See venue-report.txt for individual failures." | tee -a "$base/summary.txt"
fi
python3 - "$base" <<'PY'
from pathlib import Path
import sys
base = Path(sys.argv[1])
summary = base / 'summary.txt'
summary.write_text(summary.read_text().replace(str(base), '<run>').replace(str(Path.home()) + '/', '~/'))
PY
echo "Review $base/summary.txt and any venue-report.txt before sharing. Nothing was posted."
exit "$status"
