# Financial Analytics (BCB701) – CCA: Equity Portfolio Analysis in Snowflake

## Assignment derived from R = 53

* **Basket** (index = (53 + 13k) mod 67): DABUR, MARICO, BAJFINANCE, TATAMOTORS, DIVISLAB
* **Crypto:** ETH-USD · **Benchmark:** NIFTY 50 (^NSEI)
* **Parameters:** Rf 6.3% · VaR 95%, 10-day horizon · max weight 45% · credit PD 4%, LGD 40%, EAD ₹10 lakh
* **Window:** 1 Nov 2022 – 31 Oct 2025 (daily)

> \*\*Data note:\*\* after its October 2025 demerger, Tata Motors' price history is listed on Yahoo Finance as `TMPV.NS`. Yahoo does not adjust for the demerger (a fake −51% day on 14-Oct-2025), so both the SQL and the Python apply a corporate-action adjustment (factor 0.6054 on all prices before the ex-date).

## Files

|File|Purpose|
|-|-|
|[`CCA\_R53\_worksheet.sql`](CCA_R53_worksheet.sql)|All Snowflake SQL: setup, loading (stage + COPY INTO), cleaning, demerger adjustment, log returns, descriptive stats, correlation, covariance, beta, rolling volatility, VaR / Expected Shortfall, credit expected loss, 3-sigma anomaly detection, crypto comparison (Parts A–G)|
|[`CCA\_R53\_charts\_and\_portfolio.py`](CCA_R53_charts_and_portfolio.py)|Python charts (base-100, correlation heatmap, candlestick, distributions, rolling volatility, crypto vs stocks) and the 50,000-portfolio simulation with a 45% weight cap (min-variance and max-Sharpe)|
|[`all\_prices.csv`](all_prices.csv)|Raw daily OHLCV data for all 7 instruments from Yahoo Finance (5,548 rows)|

## How to run

1. **Snowflake:** upload `all\_prices.csv` to the stage `@FA\_DB\_R53.MARKET.RAW\_STAGE`, then run `CCA\_R53\_worksheet.sql` top to bottom with *Run All*.
2. **Python:** `pip install pandas numpy scipy matplotlib`, then `python CCA\_R53\_charts\_and\_portfolio.py` in this folder. Charts are written to `figs/`.

