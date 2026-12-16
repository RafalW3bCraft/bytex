"""Run from the demo branch root after building Bytex and the strategy tests in Release."""
import calendar
import csv
import datetime as dt
import hashlib
import json
from decimal import Decimal as D
from pathlib import Path
import subprocess
import tempfile
import zipfile

checksums = {
    "09": "7a021fb5981cfdb1a56457d68fa81360ab27350c981ddfe63112b2322df44b56",
    "10": "17168f260306752e39177a6c038bb8952f52bf08ff20e36d8da6068732621f1c",
    "11": "3df0dc85c91e2bbfa94ffeeb2ad8892361cd53321858765585f4dac472cf20ab",
}
plugin = Path("examples/community/rafalw3bcraft-driftcheck")
cli = ["dotnet", "src/Bytex.Cli/bin/Release/net10.0/bytex.dll"]
examples = ["dotnet", "run", "--project", "examples/Bytex.Examples", "-c", "Release", "--no-build", "--"]
source = json.loads((plugin / "backtest.json").read_text())


def require(ok, message):
    if not ok:
        raise ValueError(message)


def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL)


def prepare(folder, month):
    name = f"BTCUSDT-1m-2026-{month}"
    archive = Path("artifacts") / (name + ".zip")
    if not archive.exists():
        url = "https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1m/"
        with tempfile.TemporaryDirectory(dir="artifacts") as temp:
            tmp = Path(temp) / archive.name
            run("curl", "-fsSL", "--retry", "2", "--max-time", "180", url + archive.name, "-o", tmp)
            require(hashlib.sha256(tmp.read_bytes()).hexdigest() == checksums[month], "Archive mismatch")
            tmp.replace(archive)
    require(hashlib.sha256(archive.read_bytes()).hexdigest() == checksums[month], "Archive mismatch")
    raw = folder / "ohlcv.csv"
    with zipfile.ZipFile(archive) as z:
        raw.write_bytes(z.read(name + ".csv"))
    first = int(dt.datetime(2026, int(month), 1, tzinfo=dt.timezone.utc).timestamp()) * 10**6
    with raw.open() as f:
        bars = [(int(row[6]), D(row[4])) for row in csv.reader(f)]
    require(len(bars) == calendar.monthrange(2026, int(month))[1] * 1440, "Incomplete series")
    require(all(t == first + (i+1)*60_000_000 - 1 and p > 0 for i, (t, p) in enumerate(bars)), "Invalid close")
    catalog = folder / "catalog"
    run(*examples, "write-sample-catalog", catalog, "0")
    run(*cli, "catalog", "import-csv", "--path", catalog, "--file", raw, "--kind", "bars",
        "--instrument", "bx-market:v2/SIM/BTCUSDT", "--candle-series", source["data"][0]["candleSeries"],
        "--timestamp-format", "unix_us", "--no-header", "--columns", "timestamp=6,open=1,high=2,low=3,close=4,volume=5")
    return bars


def replay(folder, month, cap, bars):
    cfg = json.loads(json.dumps(source))
    cfg["data"][0]["catalogPath"] = (folder / "catalog").as_posix()
    cfg["strategies"][0]["payload"]["concentrationCap"] = cap
    out = folder / str(cap)
    config = folder / ("control.json" if cap == 1 else "filtered.json")
    config.write_text(json.dumps(cfg))
    run(*cli, "--plugins", plugin / "bin/Release/net10.0", "backtest", "--config", config, "--output", out)
    data = json.loads((out / "driftcheck/result.json").read_text(), parse_float=D)
    require(data["iterations"] == len(bars) and not data["faultedStrategies"], "Replay failed")
    stats = next(c for c in data["currencies"] if c["currency"] == "USDT")
    gross = fees = qty = D(0)
    prices = {t*1000: p for t, p in bars}
    for f in data["fills"]:
        amount = D(f["lastQty"]) * {"buy": 1, "sell": -1}[f["side"]]
        qty += amount
        price = D(f["lastPx"])
        require(0 <= qty <= D("0.01") and prices[f["eventTime"]] == price, "Unexpected fill")
        gross -= amount * price
        cost, unit = f["commission"].split()
        require(unit == "USDT", "Unexpected fee currency")
        fees += D(cost)
    require(qty == 0 and data["trades"]["openPositions"] == 0, "Unclosed position")
    require(fees == stats["totalCommissions"] and gross - fees == stats["totalPnl"], "P&L mismatch")
    require(stats["endingBalance"] == 10000 + gross - fees, "Balance mismatch")
    return [f"2026-{month}", cap, len(bars), len(data["fills"]), gross, fees, gross-fees, stats["maxDrawdownPercent"]]


if __name__ == "__main__":
    Path("artifacts").mkdir(exist_ok=True)
    base = Path(tempfile.mkdtemp(dir="artifacts", prefix="history-")).resolve().relative_to(Path.cwd())
    print("Results in", base, flush=True)
    with (base / "history.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["Month_UTC", "Cap", "Bars", "Fills", "Gross_USDT", "Fees_USDT", "Net_USDT", "Max_drawdown_percent"])
        for month in checksums:
            folder = base / month
            folder.mkdir()
            candles = prepare(folder, month)
            for cap in [1, 0.25]:
                row = replay(folder, month, cap, candles)
                writer.writerow(row)
                print(*row, flush=True)
