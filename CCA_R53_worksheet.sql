/* =====================================================================
   FINANCIAL ANALYTICS (BCB701) - CCA Snowflake Mini-Project
   Sonu Soni | USN 1BY23CB053 | Roll number R = 53
   Basket : DABUR, MARICO, BAJFINANCE, TATAMOTORS, DIVISLAB
   Index  : NSEI (NIFTY 50)      Crypto : ETH_USD
   Rf 6.3% | VaR 95% | h = 10 days | weight cap 45%
   Credit : PD 4% | recovery 60% (LGD 40%) | EAD 10 lakh
   Note   : TATAMOTORS = Yahoo ticker TMPV.NS (renamed after the Oct-2025
            demerger); its prices are demerger-adjusted in Part B.
   Window : 01-Nov-2022 to 31-Oct-2025

   HOW TO RUN: select a whole section and use "Run All" (the Run button
   only runs the statement under the cursor). Screenshot each result grid
   for the report.
   ===================================================================== */


/* ---------------------------------------------------------------------
   SECTION 0 - SETUP (run once)
   --------------------------------------------------------------------- */
CREATE WAREHOUSE IF NOT EXISTS fa_wh
  WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE;
CREATE DATABASE IF NOT EXISTS fa_db_r53;
CREATE SCHEMA   IF NOT EXISTS fa_db_r53.market;
USE WAREHOUSE fa_wh;  USE DATABASE fa_db_r53;  USE SCHEMA market;

-- Parameters used throughout (session variables)
SET rf        = 0.063;        -- risk-free rate
SET conf      = 0.95;         -- VaR confidence (PERCENTILE_CONT needs a literal, so Part E uses 0.05 = 1 - 0.95)
SET z         = 1.644854;     -- z-score for 95% (one-tailed)
SET h         = 10;           -- VaR horizon in days
SET notional  = 1000000;      -- Rs 10,00,000
SET tdays     = 248;          -- NSE trading days per year (for annualising)

-- Highest-weight stock of the max-Sharpe portfolio (Part F: DIVISLAB, ~43%)
SET var_stock = 'DIVISLAB';


/* =====================================================================
   PART A - DATA & PLATFORM
   all_prices.csv (downloaded with yfinance) was uploaded to an internal
   stage through Snowsight (Upload Files) and bulk-loaded with COPY INTO.
   ===================================================================== */
CREATE STAGE IF NOT EXISTS fa_db_r53.market.raw_stage;
CREATE OR REPLACE TABLE fa_db_r53.market.all_prices (
    ticker STRING, trade_date STRING,
    open FLOAT, high FLOAT, low FLOAT, close FLOAT, volume FLOAT);
-- (upload all_prices.csv to @fa_db_r53.market.raw_stage in Snowsight, then:)
COPY INTO fa_db_r53.market.all_prices
  FROM @fa_db_r53.market.raw_stage/all_prices.csv
  FILE_FORMAT = (TYPE = CSV SKIP_HEADER = 1 EMPTY_FIELD_AS_NULL = TRUE);

SHOW TABLES IN SCHEMA fa_db_r53.market;            -- screenshot for the report

-- A1. Rows loaded per instrument
SELECT ticker,
       COUNT(*)                 AS rows_loaded,
       MIN(TO_DATE(trade_date)) AS first_date,
       MAX(TO_DATE(trade_date)) AS last_date
FROM   fa_db_r53.market.all_prices
GROUP  BY ticker
ORDER  BY ticker;


/* =====================================================================
   PART B - CLEANING & PREPARATION
   ===================================================================== */

-- B1. Diagnose the raw table: duplicates and missing closes
SELECT ticker,
       COUNT(*)                                   AS rows_raw,
       COUNT(*) - COUNT(DISTINCT trade_date)      AS duplicate_rows,
       COUNT_IF(close IS NULL)                    AS null_close
FROM   fa_db_r53.market.all_prices
GROUP  BY ticker
ORDER  BY ticker;

-- B2. Remove duplicates (keep one row per ticker per date) and cast date
CREATE OR REPLACE TABLE fa_db_r53.market.prices_dedup AS
SELECT ticker,
       TO_DATE(trade_date) AS trade_date,
       open, high, low, close, volume
FROM   fa_db_r53.market.all_prices
QUALIFY ROW_NUMBER() OVER (
          PARTITION BY ticker, TO_DATE(trade_date)
          ORDER BY IFF(close IS NULL, 1, 0), volume DESC NULLS LAST) = 1;

-- B2b. CORPORATE ACTION: Tata Motors demerger (commercial-vehicle business
--      spun off, ex-date 14-Oct-2025). Yahoo does not adjust for it, so the raw
--      close falls 660.75 -> 395.45 (a fake -51% log return). Scale every price
--      before the ex-date by factor = open(14-Oct) / close(13-Oct) = 0.6054.
CREATE OR REPLACE TABLE fa_db_r53.market.corp_actions AS
SELECT 'TATAMOTORS' AS ticker, TO_DATE('2025-10-14') AS ex_date,
       (SELECT open  FROM fa_db_r53.market.prices_dedup WHERE ticker = 'TATAMOTORS' AND trade_date = '2025-10-14') /
       (SELECT close FROM fa_db_r53.market.prices_dedup WHERE ticker = 'TATAMOTORS' AND trade_date = '2025-10-13') AS adj_factor;

CREATE OR REPLACE TABLE fa_db_r53.market.prices_adj AS
SELECT p.ticker, p.trade_date,
       p.open  * IFF(p.trade_date < c.ex_date, c.adj_factor, 1) AS open,
       p.high  * IFF(p.trade_date < c.ex_date, c.adj_factor, 1) AS high,
       p.low   * IFF(p.trade_date < c.ex_date, c.adj_factor, 1) AS low,
       p.close * IFF(p.trade_date < c.ex_date, c.adj_factor, 1) AS close,
       p.volume, (p.trade_date < c.ex_date) AS ca_adjusted
FROM fa_db_r53.market.prices_dedup p
LEFT JOIN fa_db_r53.market.corp_actions c ON c.ticker = p.ticker;

-- Evidence: raw vs adjusted Tata Motors returns around the ex-date
SELECT d.trade_date, ROUND(d.close, 2) AS raw_close, ROUND(a.close, 2) AS adjusted_close,
       ROUND(LN(d.close / LAG(d.close) OVER (ORDER BY d.trade_date)) * 100, 2) AS raw_log_ret_pct,
       ROUND(LN(a.close / LAG(a.close) OVER (ORDER BY a.trade_date)) * 100, 2) AS adjusted_log_ret_pct
FROM fa_db_r53.market.prices_dedup d
JOIN fa_db_r53.market.prices_adj a ON a.ticker = d.ticker AND a.trade_date = d.trade_date
WHERE d.ticker = 'TATAMOTORS' AND d.trade_date BETWEEN '2025-10-09' AND '2025-10-17'
ORDER BY d.trade_date;

-- B3. Common trading calendar = every date on which the Indian market traded
--     (NSEI or any of the five stocks). Crypto trades 7 days a week, so its
--     weekend rows drop out here; it is analysed on its own calendar in Part G.
CREATE OR REPLACE TABLE fa_db_r53.market.calendar AS
SELECT DISTINCT trade_date
FROM   fa_db_r53.market.prices_adj
WHERE  ticker <> 'ETH_USD';

-- B4. Align every instrument to that calendar and FORWARD-FILL missing prices
CREATE OR REPLACE TABLE fa_db_r53.market.prices_clean AS
WITH grid AS (
    SELECT t.ticker, c.trade_date
    FROM  (SELECT DISTINCT ticker FROM fa_db_r53.market.prices_adj) t
    CROSS JOIN fa_db_r53.market.calendar c
),
joined AS (
    SELECT g.ticker, g.trade_date,
           p.open, p.high, p.low, p.close, p.volume,
           (p.close IS NULL) AS was_missing
    FROM   grid g
    LEFT JOIN fa_db_r53.market.prices_adj p
           ON p.ticker = g.ticker AND p.trade_date = g.trade_date
)
SELECT ticker, trade_date, open, high, low, volume,
       COALESCE(close,
                LAG(close) IGNORE NULLS OVER (PARTITION BY ticker ORDER BY trade_date)
       ) AS close,
       was_missing
FROM   joined;

-- B5. Before / after report  (screenshot this table)
WITH raw AS (
    SELECT ticker, COUNT(*) AS rows_raw
    FROM fa_db_r53.market.all_prices GROUP BY ticker),
dedup AS (
    SELECT ticker, COUNT(*) AS rows_after_dedup
    FROM fa_db_r53.market.prices_dedup GROUP BY ticker),
clean AS (
    SELECT ticker,
           COUNT_IF(close IS NOT NULL)                  AS rows_after_align,
           COUNT_IF(was_missing AND close IS NOT NULL)  AS gaps_forward_filled
    FROM fa_db_r53.market.prices_clean GROUP BY ticker)
SELECT r.ticker, r.rows_raw,
       r.rows_raw - d.rows_after_dedup AS duplicates_removed,
       d.rows_after_dedup,
       c.gaps_forward_filled,
       c.rows_after_align
FROM raw r JOIN dedup d USING (ticker) JOIN clean c USING (ticker)
ORDER BY r.ticker;

-- B6. Daily LOG RETURNS with LAG (every later query reads this view)
CREATE OR REPLACE VIEW fa_db_r53.market.returns AS
SELECT ticker, trade_date, close,
       LN(close / LAG(close) OVER (PARTITION BY ticker ORDER BY trade_date)) AS log_ret
FROM   fa_db_r53.market.prices_clean
WHERE  close IS NOT NULL;

-- Crypto on its native 7-day calendar (ETH) (used in Part G)
CREATE OR REPLACE VIEW fa_db_r53.market.crypto_returns AS
SELECT ticker, trade_date, close,
       LN(close / LAG(close) OVER (PARTITION BY ticker ORDER BY trade_date)) AS log_ret
FROM   fa_db_r53.market.prices_dedup
WHERE  ticker = 'ETH_USD' AND close IS NOT NULL;

SELECT * FROM fa_db_r53.market.returns WHERE ticker = 'DIVISLAB' ORDER BY trade_date LIMIT 10;


/* =====================================================================
   PART C - DESCRIPTIVE & DISTRIBUTIONAL STATISTICS
   Note: Snowflake KURTOSIS() returns EXCESS kurtosis (normal = 0).
   Jarque-Bera = n/6 * (S^2 + K^2/4); > 5.99 rejects normality at 5%.
   ===================================================================== */
SELECT ticker,
       COUNT(log_ret)                               AS n_obs,
       ROUND(AVG(log_ret)    * 100, 4)              AS mean_pct,
       ROUND(MEDIAN(log_ret) * 100, 4)              AS median_pct,
       ROUND(STDDEV(log_ret) * 100, 4)              AS daily_vol_pct,
       ROUND(STDDEV(log_ret) * SQRT($tdays) * 100, 2) AS annual_vol_pct,
       ROUND(MIN(log_ret) * 100, 2)                 AS worst_day_pct,
       ROUND(MAX(log_ret) * 100, 2)                 AS best_day_pct,
       ROUND(SKEW(log_ret), 3)                      AS skewness,
       ROUND(KURTOSIS(log_ret), 3)                  AS excess_kurtosis,
       ROUND(COUNT(log_ret) / 6.0 *
             (POWER(SKEW(log_ret), 2) + POWER(KURTOSIS(log_ret), 2) / 4), 1) AS jarque_bera
FROM   fa_db_r53.market.returns
WHERE  log_ret IS NOT NULL
  AND  ticker NOT IN ('ETH_USD')
GROUP  BY ticker
ORDER  BY excess_kurtosis DESC;


/* =====================================================================
   PART D - EXPLORATORY ANALYSIS
   ===================================================================== */

-- D1. 5x5 correlation matrix (pivoted)
SELECT a.ticker AS stock,
  ROUND(CORR(IFF(b.ticker='BAJFINANCE',   a.log_ret, NULL), IFF(b.ticker='BAJFINANCE',   b.log_ret, NULL)), 3) AS bajfinance,
  ROUND(CORR(IFF(b.ticker='DABUR', a.log_ret, NULL), IFF(b.ticker='DABUR', b.log_ret, NULL)), 3) AS dabur,
  ROUND(CORR(IFF(b.ticker='DIVISLAB',   a.log_ret, NULL), IFF(b.ticker='DIVISLAB',   b.log_ret, NULL)), 3) AS divislab,
  ROUND(CORR(IFF(b.ticker='MARICO',    a.log_ret, NULL), IFF(b.ticker='MARICO',    b.log_ret, NULL)), 3) AS marico,
  ROUND(CORR(IFF(b.ticker='TATAMOTORS',   a.log_ret, NULL), IFF(b.ticker='TATAMOTORS',   b.log_ret, NULL)), 3) AS tatamotors
FROM fa_db_r53.market.returns a
JOIN fa_db_r53.market.returns b ON a.trade_date = b.trade_date
WHERE a.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
  AND b.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
GROUP BY a.ticker
ORDER BY a.ticker;

-- D2. The 10 unique pairs ranked: top row = moves most together, bottom = least
SELECT a.ticker AS stock_1, b.ticker AS stock_2,
       ROUND(CORR(a.log_ret, b.log_ret), 3) AS correlation
FROM fa_db_r53.market.returns a
JOIN fa_db_r53.market.returns b ON a.trade_date = b.trade_date AND a.ticker < b.ticker
WHERE a.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
  AND b.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
GROUP BY a.ticker, b.ticker
ORDER BY correlation DESC;

-- D3. Long-format correlation grid (for the heatmap / Power BI matrix)
CREATE OR REPLACE VIEW fa_db_r53.market.v_corr AS
SELECT a.ticker AS stock_1, b.ticker AS stock_2,
       ROUND(CORR(a.log_ret, b.log_ret), 3) AS correlation
FROM fa_db_r53.market.returns a
JOIN fa_db_r53.market.returns b ON a.trade_date = b.trade_date
WHERE a.ticker NOT IN ('NSEI','ETH_USD') AND b.ticker NOT IN ('NSEI','ETH_USD')
GROUP BY a.ticker, b.ticker;

-- D4. Base-100 performance index (for the normalised price chart)
CREATE OR REPLACE VIEW fa_db_r53.market.v_norm100 AS
SELECT ticker, trade_date,
       100 * close / FIRST_VALUE(close) OVER (PARTITION BY ticker ORDER BY trade_date) AS idx100
FROM fa_db_r53.market.prices_clean
WHERE close IS NOT NULL AND ticker NOT IN ('ETH_USD');

-- Final value of 100 invested (headline numbers for the chart caption)
SELECT ticker, ROUND(idx100, 1) AS value_of_100_at_end
FROM fa_db_r53.market.v_norm100
QUALIFY ROW_NUMBER() OVER (PARTITION BY ticker ORDER BY trade_date DESC) = 1
ORDER BY value_of_100_at_end DESC;

-- D5. Candlestick data: DIVISLAB, February 2023 (month of its worst day)
SELECT trade_date, open, high, low, close, volume
FROM fa_db_r53.market.prices_adj
WHERE ticker = 'DIVISLAB'
  AND trade_date BETWEEN '2023-02-01' AND '2023-02-28'
ORDER BY trade_date;


/* =====================================================================
   PART F (run BEFORE Part E) - PORTFOLIO INPUTS
   The random-portfolio simulation itself runs in the Colab notebook,
   using the returns pulled from this database. Then set $var_stock above.
   ===================================================================== */

-- F1. Annualised return and volatility
SELECT ticker,
       ROUND(AVG(log_ret) * $tdays * 100, 2)          AS ann_return_pct,
       ROUND(STDDEV(log_ret) * SQRT($tdays) * 100, 2) AS ann_vol_pct,
       ROUND((AVG(log_ret) * $tdays - $rf) /
             (STDDEV(log_ret) * SQRT($tdays)), 3)     AS sharpe_standalone
FROM fa_db_r53.market.returns
WHERE log_ret IS NOT NULL AND ticker NOT IN ('ETH_USD')
GROUP BY ticker
ORDER BY ann_return_pct DESC;

-- F2. Annualised covariance matrix (x 248)
SELECT a.ticker AS stock,
  ROUND(COVAR_SAMP(IFF(b.ticker='BAJFINANCE',   a.log_ret, NULL), IFF(b.ticker='BAJFINANCE',   b.log_ret, NULL)) * $tdays, 5) AS bajfinance,
  ROUND(COVAR_SAMP(IFF(b.ticker='DABUR', a.log_ret, NULL), IFF(b.ticker='DABUR', b.log_ret, NULL)) * $tdays, 5) AS dabur,
  ROUND(COVAR_SAMP(IFF(b.ticker='DIVISLAB',   a.log_ret, NULL), IFF(b.ticker='DIVISLAB',   b.log_ret, NULL)) * $tdays, 5) AS divislab,
  ROUND(COVAR_SAMP(IFF(b.ticker='MARICO',    a.log_ret, NULL), IFF(b.ticker='MARICO',    b.log_ret, NULL)) * $tdays, 5) AS marico,
  ROUND(COVAR_SAMP(IFF(b.ticker='TATAMOTORS',   a.log_ret, NULL), IFF(b.ticker='TATAMOTORS',   b.log_ret, NULL)) * $tdays, 5) AS tatamotors
FROM fa_db_r53.market.returns a
JOIN fa_db_r53.market.returns b ON a.trade_date = b.trade_date
WHERE a.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
  AND b.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
GROUP BY a.ticker
ORDER BY a.ticker;

-- F3. Beta vs NIFTY 50 (plus correlation and R-squared with the market)
CREATE OR REPLACE VIEW fa_db_r53.market.v_beta AS
SELECT s.ticker,
       ROUND(REGR_SLOPE(s.log_ret, m.log_ret), 3) AS beta,
       ROUND(CORR(s.log_ret, m.log_ret), 3)       AS corr_with_nifty,
       ROUND(REGR_R2(s.log_ret, m.log_ret), 3)    AS r_squared
FROM fa_db_r53.market.returns s
JOIN fa_db_r53.market.returns m
  ON s.trade_date = m.trade_date AND m.ticker = 'NSEI'
WHERE s.ticker NOT IN ('NSEI')
GROUP BY s.ticker;

SELECT * FROM fa_db_r53.market.v_beta ORDER BY beta DESC;

-- F4. 30-day rolling volatility (annualised) for TATAMOTORS
SELECT trade_date,
       ROUND(STDDEV(log_ret) OVER (ORDER BY trade_date
             ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) * SQRT($tdays) * 100, 2) AS roll_vol_30_ann_pct
FROM fa_db_r53.market.returns
WHERE ticker = 'TATAMOTORS' AND log_ret IS NOT NULL
ORDER BY trade_date;

-- Summary of the rolling-vol series (peak, trough, and when)
WITH rv AS (
  SELECT trade_date,
         STDDEV(log_ret) OVER (ORDER BY trade_date
               ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) * SQRT($tdays) * 100 AS rv
  FROM fa_db_r53.market.returns
  WHERE ticker = 'TATAMOTORS' AND log_ret IS NOT NULL
  QUALIFY ROW_NUMBER() OVER (ORDER BY trade_date) >= 30)
SELECT ROUND(MAX(rv),1) AS peak_vol_pct,  MAX_BY(trade_date, rv) AS peak_date,
       ROUND(MIN(rv),1) AS low_vol_pct,   MIN_BY(trade_date, rv) AS low_date,
       ROUND(MEDIAN(rv),1) AS median_vol_pct
FROM rv;


/* =====================================================================
   PART E - RISK ANALYTICS   (uses $var_stock, $conf, $z, $h, $notional)
   Rupee VaR = VaR% x notional (log-return approximation; for exactness
   use (1 - EXP(-VaR%)) x notional - the difference is tiny).
   ===================================================================== */

-- E1. Historical-Simulation vs Parametric VaR on Rs 10,00,000 in $var_stock
WITH s AS (
  SELECT -PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) AS hs_var_pct,
         AVG(log_ret)    AS mu,
         STDDEV(log_ret) AS sd
  FROM fa_db_r53.market.returns
  WHERE ticker = $var_stock AND log_ret IS NOT NULL),
es AS (
  SELECT -AVG(r.log_ret) AS hs_es_pct
  FROM fa_db_r53.market.returns r, s
  WHERE r.ticker = $var_stock AND r.log_ret <= -s.hs_var_pct)
SELECT $var_stock                                            AS stock,
       ROUND(hs_var_pct * 100, 3)                            AS hs_var_1d_pct,
       ROUND(hs_var_pct * $notional, 0)                      AS hs_var_1d_inr,
       ROUND(hs_var_pct * $notional * SQRT($h), 0)           AS hs_var_10d_inr,
       ROUND(($z * sd - mu) * 100, 3)                        AS param_var_1d_pct,
       ROUND(($z * sd - mu) * $notional, 0)                  AS param_var_1d_inr,
       ROUND(($z * sd * SQRT($h) - mu * $h) * $notional, 0)  AS param_var_10d_inr,
       ROUND(hs_es_pct * $notional, 0)                       AS hs_expected_shortfall_1d_inr,
       ROUND((hs_var_pct - ($z * sd - mu)) * $notional, 0)   AS gap_hs_minus_param_inr
FROM s, es;

-- E2. Same VaR for all five stocks (context table)
SELECT ticker,
       ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) * $notional, 0)            AS hs_var_1d_inr,
       ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) * $notional * SQRT($h), 0) AS hs_var_10d_inr,
       ROUND(($z * STDDEV(log_ret) - AVG(log_ret)) * $notional, 0)                                  AS param_var_1d_inr
FROM fa_db_r53.market.returns
WHERE log_ret IS NOT NULL AND ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
GROUP BY ticker
ORDER BY hs_var_1d_inr DESC;

-- E3. Backtest: how many days actually lost more than the 1-day VaR?
--     (Expected about 5% of days at 95% confidence.)
WITH s AS (
  SELECT -PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) AS hs_var,
         $z * STDDEV(log_ret) - AVG(log_ret)                          AS p_var
  FROM fa_db_r53.market.returns WHERE ticker = $var_stock AND log_ret IS NOT NULL)
SELECT COUNT(*)                                   AS n_days,
       COUNT_IF(r.log_ret < -s.hs_var)            AS breaches_hs,
       COUNT_IF(r.log_ret < -s.p_var)             AS breaches_param,
       ROUND(COUNT_IF(r.log_ret < -s.p_var) / COUNT(*) * 100, 2) AS param_breach_rate_pct
FROM fa_db_r53.market.returns r, s
WHERE r.ticker = $var_stock AND r.log_ret IS NOT NULL;

-- E4. Credit-risk scenario: EL = PD x LGD x EAD, then stress PD x 3
SELECT 'Base'     AS scenario, 0.04 AS pd, 0.40 AS lgd, 1000000 AS ead_inr, 0.04 * 0.40 * 1000000 AS expected_loss_inr
UNION ALL
SELECT 'Stressed (PD x 3)',    0.12,       0.40,        1000000,            0.12 * 0.40 * 1000000;


/* =====================================================================
   PART G - ADVANCED APPLICATION (Module 5)
   ===================================================================== */

-- G1. 3-sigma anomaly-day COUNT per instrument
CREATE OR REPLACE VIEW fa_db_r53.market.v_anomaly AS
WITH st AS (
  SELECT ticker, AVG(log_ret) AS m, STDDEV(log_ret) AS s
  FROM fa_db_r53.market.returns WHERE log_ret IS NOT NULL GROUP BY ticker)
SELECT r.ticker, COUNT(*) AS outlier_days,
       COUNT_IF(r.log_ret < x.m) AS down_outliers,
       COUNT_IF(r.log_ret > x.m) AS up_outliers
FROM fa_db_r53.market.returns r JOIN st x ON r.ticker = x.ticker
WHERE ABS(r.log_ret - x.m) > 3 * x.s
GROUP BY r.ticker;

SELECT a.*,
       ROUND(a.outlier_days / n.n * 100, 2) AS pct_of_days,
       ROUND(n.n * 0.0027, 1)               AS expected_if_normal
FROM fa_db_r53.market.v_anomaly a
JOIN (SELECT ticker, COUNT(log_ret) AS n FROM fa_db_r53.market.returns GROUP BY ticker) n USING (ticker)
ORDER BY outlier_days DESC;

-- G2. Every anomaly day, with z-score and what NIFTY did that day
--     (a stock-specific shock if NIFTY was calm; a market shock if it moved too)
WITH st AS (
  SELECT ticker, AVG(log_ret) AS m, STDDEV(log_ret) AS s
  FROM fa_db_r53.market.returns WHERE log_ret IS NOT NULL GROUP BY ticker)
SELECT r.ticker, r.trade_date,
       ROUND(r.log_ret * 100, 2)         AS return_pct,
       ROUND((r.log_ret - x.m) / x.s, 2) AS z_score,
       ROUND(n.log_ret * 100, 2)         AS nifty_return_pct
FROM fa_db_r53.market.returns r
JOIN st x ON r.ticker = x.ticker
LEFT JOIN fa_db_r53.market.returns n ON n.trade_date = r.trade_date AND n.ticker = 'NSEI'
WHERE ABS(r.log_ret - x.m) > 3 * x.s
  AND r.ticker IN ('BAJFINANCE','DABUR','DIVISLAB','MARICO','TATAMOTORS')
ORDER BY r.ticker, r.trade_date;

-- G3. Crypto vs stocks: volatility and kurtosis
--     ETH on its native 365-day calendar; stocks on 248 trading days
SELECT 'ETH_USD (native, 7-day)' AS instrument,
       COUNT(log_ret)                                AS n_obs,
       ROUND(STDDEV(log_ret) * 100, 3)               AS daily_vol_pct,
       ROUND(STDDEV(log_ret) * SQRT(365) * 100, 2)   AS annual_vol_pct,
       ROUND(SKEW(log_ret), 3)                       AS skewness,
       ROUND(KURTOSIS(log_ret), 3)                   AS excess_kurtosis,
       ROUND(MIN(log_ret) * 100, 2)                  AS worst_day_pct,
       ROUND(MAX(log_ret) * 100, 2)                  AS best_day_pct
FROM fa_db_r53.market.crypto_returns WHERE log_ret IS NOT NULL
UNION ALL
SELECT ticker,
       COUNT(log_ret),
       ROUND(STDDEV(log_ret) * 100, 3),
       ROUND(STDDEV(log_ret) * SQRT($tdays) * 100, 2),
       ROUND(SKEW(log_ret), 3),
       ROUND(KURTOSIS(log_ret), 3),
       ROUND(MIN(log_ret) * 100, 2),
       ROUND(MAX(log_ret) * 100, 2)
FROM fa_db_r53.market.returns
WHERE log_ret IS NOT NULL AND ticker NOT IN ('ETH_USD')
GROUP BY ticker
ORDER BY annual_vol_pct DESC;

-- G4. Crypto's relationship to Indian equities (aligned calendar)
SELECT ROUND(CORR(x.log_ret, n.log_ret), 3) AS corr_eth_nifty
FROM fa_db_r53.market.returns x
JOIN fa_db_r53.market.returns n ON x.trade_date = n.trade_date
WHERE x.ticker = 'ETH_USD' AND n.ticker = 'NSEI';


/* =====================================================================
   OPTIONAL - Power BI views
   ===================================================================== */
CREATE OR REPLACE VIEW fa_db_r53.market.v_stats AS
SELECT ticker, ROUND(AVG(log_ret)*100,3) AS mean_pct,
       ROUND(STDDEV(log_ret)*100,3) AS vol_pct,
       ROUND(SKEW(log_ret),3) AS skewness, ROUND(KURTOSIS(log_ret),3) AS excess_kurt
FROM fa_db_r53.market.returns WHERE log_ret IS NOT NULL GROUP BY ticker;
