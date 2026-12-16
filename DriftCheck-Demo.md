# DriftCheck · Same gain, different path

[Watch the 55-second demo](https://github.com/RafalW3bCraft/bytex/raw/refs/heads/driftcheck-demo/DriftCheck.mp4) · [Narration](DriftCheck.mp3) · [Captions](DriftCheck.srt) · [DoraHacks](https://dorahacks.io/build/54993) · [PR #2050](https://github.com/BYTEX-TRADE/bytex/pull/2050) · [Run report #2049](https://github.com/BYTEX-TRADE/bytex/issues/2049)

Two test paths rise from 100 to 102.40 in 24 minutes. The largest positive return accounts for 4.26% of squared upside returns in the steady climb and 99.95% in the jump. A 25% cap lets the first entry through and skips the second. The [test](examples/community/rafalw3bcraft-driftcheck/tests/SignalTests.cs) also checks a two-jump path.

## Check the claim

Download [DriftCheck-Run.sh](DriftCheck-Run.sh) and inspect it. In a writable Linux directory with Bash, curl, tar, sha256sum, sed and Python 3, run the following command. The script downloads a checksum-pinned source snapshot, uses .NET SDK 10 or installs a temporary SDK on Linux x64, restores packages and runs the synthetic comparison. The replay-only flag skips external venue tests.

```bash
bash DriftCheck-Run.sh --replay-only
```

Expect 18 passing tests, 122 filtered fills and 124 control fills. The [strategy README](examples/community/rafalw3bcraft-driftcheck/README.md) includes manual steps, assumptions and the submitted result. The [submitted snapshot](https://github.com/RafalW3bCraft/bytex/tree/3b96e00381edf0e5721344fbba305d6635e76bb6) is unchanged.

## Does the result hold in other months?

Each month starts independently with 10,000 USDT on SIM. Both runs use identical BTC/USDT minute candles and 0.10% taker fees. The only strategy change is the concentration cap, from 1.0 to 0.25. September and October are additional retrospective checks. The video covers November.

| 2026 UTC | Fills off → on | Net USDT off → on | Max drawdown off → on |
|---|---:|---:|---:|
| September | 536 → 186 | −444.96 → −116.11 | 4.45% → 1.17% |
| October | 460 → 136 | −373.05 → −89.94 | 3.76% → 0.93% |
| November | 774 → 246 | −545.58 → −212.65 | 5.55% → 2.13% |

All six simulations lost money. In November the filter reduced gross P&L by 17.54 USDT and saved 350.47 USDT in fees. The net loss shrank 61%. Fees outweighed gross gains even in the two months when filtered gross P&L was positive. The runs assume simulated close fills without extra slippage. These results provide no basis for live deployment.

![November SIM equity and fees](DriftCheck-November.png)

## Reproduce the historical comparison

Use a fresh checkout with .NET 10, Python 3.10+, curl and internet access. The [runner](DriftCheck-History.py) downloads public Binance archives, checks SHA-256 digests, validates timestamps and reconciles fills, fees, ending balances and exposure. No exchange credentials are needed. Compare the printed history.csv with [the recorded results](DriftCheck-History.csv).

```bash
git clone --branch driftcheck-demo --single-branch https://github.com/RafalW3bCraft/bytex.git
cd bytex
dotnet build -c Release -m:1
dotnet test examples/community/rafalw3bcraft-driftcheck/tests -c Release -m:1
python3 DriftCheck-History.py
```

Two independent invocations produced byte-identical CSV summaries across 131,040 distinct minutes. The focused .NET 10.0.405 tests passed locally with 98.68% line coverage and 98.48% branch coverage for the DriftCheck assembly. Upstream CI is separate. The author supplied a personal run of the original synthetic comparison and venue checks. AI assisted implementation, testing, the additional replays and demo preparation. Narration uses ElevenLabs George. All orders in this example are simulated.
