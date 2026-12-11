CREATE WAREHOUSE IF NOT EXISTS fa_wh
  WAREHOUSE_SIZE='XSMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE;
CREATE DATABASE IF NOT EXISTS fa_db;
CREATE SCHEMA IF NOT EXISTS fa_db.market;
USE WAREHOUSE fa_wh;
USE DATABASE fa_db;
USE SCHEMA market;

SHOW SCHEMAS IN DATABASE fa_db;

ALTER USER saanvibhandiwad SET PASSWORD = 'Sumi@123' MUST_CHANGE_PASSWORD = FALSE;

ALTER USER saanvibhandiwad SET PASSWORD = 'Sumi@123' MUST_CHANGE_PASSWORD = FALSE;

SELECT CURRENT_USER();

ALTER USER "saanvibhandiwad" SET PASSWORD = 'Sumi@123' MUST_CHANGE_PASSWORD = FALSE;

ALTER USER "saanvibhandiwad" SET LOGIN_NAME = 'saanvibhandiwad';

SELECT ticker, COUNT(*) AS n_rows, MIN(trade_date) AS first_day, MAX(trade_date) AS last_day
FROM fa_db.market.all_prices
GROUP BY ticker ORDER BY ticker;

DESC TABLE fa_db.market.all_prices;

SELECT ticker,
       COUNT(*) AS total_rows,
       COUNT(*) - COUNT(DISTINCT trade_date) AS duplicate_rows,
       COUNT_IF(close IS NULL) AS null_close
FROM fa_db.market.all_prices
GROUP BY ticker ORDER BY ticker;

CREATE OR REPLACE TABLE fa_db.market.prices_clean AS
SELECT ticker, trade_date::DATE AS trade_date, open, high, low, close, volume
FROM fa_db.market.all_prices
QUALIFY ROW_NUMBER() OVER (PARTITION BY ticker, trade_date::DATE ORDER BY trade_date) = 1;

CREATE OR REPLACE TABLE fa_db.market.prices_clean AS
SELECT ticker,
       TO_TIMESTAMP_NTZ(trade_date/1000000000)::DATE AS trade_date,
       open, high, low, close, volume
FROM fa_db.market.all_prices
QUALIFY ROW_NUMBER() OVER (
          PARTITION BY ticker, TO_TIMESTAMP_NTZ(trade_date/1000000000)::DATE
          ORDER BY trade_date) = 1;

SELECT ticker, COUNT(*) AS n_rows, MIN(trade_date) AS first_day, MAX(trade_date) AS last_day
FROM fa_db.market.prices_clean
GROUP BY ticker ORDER BY ticker;

SELECT ticker,
       COUNT(*) AS total_rows,
       COUNT(*) - COUNT(DISTINCT trade_date) AS duplicate_rows,
       COUNT_IF(close IS NULL) AS null_close
FROM fa_db.market.all_prices
GROUP BY ticker ORDER BY ticker;

CREATE OR REPLACE TABLE fa_db.market.prices_aligned AS
WITH cal AS (SELECT DISTINCT trade_date FROM fa_db.market.prices_clean WHERE ticker = 'NSEI'),
     tk  AS (SELECT DISTINCT ticker FROM fa_db.market.prices_clean),
     grid AS (SELECT t.ticker, c.trade_date FROM tk t CROSS JOIN cal c)
SELECT g.ticker, g.trade_date,
       p.close AS close_raw,
       LAST_VALUE(p.close IGNORE NULLS) OVER (
           PARTITION BY g.ticker ORDER BY g.trade_date
           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS close,
       (p.close IS NULL) AS was_filled
FROM grid g
LEFT JOIN fa_db.market.prices_clean p
  ON p.ticker = g.ticker AND p.trade_date = g.trade_date;

  CREATE OR REPLACE VIEW fa_db.market.returns AS
SELECT ticker, trade_date, close,
       LN(close / LAG(close) OVER (PARTITION BY ticker ORDER BY trade_date)) AS log_ret
FROM fa_db.market.prices_aligned;

SELECT a.ticker,
       COUNT(*) AS rows_after,
       COUNT_IF(a.was_filled) AS gaps_filled,
       COUNT_IF(r.log_ret IS NOT NULL) AS returns_computed
FROM fa_db.market.prices_aligned a
JOIN fa_db.market.returns r ON a.ticker = r.ticker AND a.trade_date = r.trade_date
GROUP BY a.ticker ORDER BY a.ticker;

SELECT ticker,
       ROUND(AVG(log_ret)*100, 4)    AS mean_pct,
       ROUND(MEDIAN(log_ret)*100, 4) AS median_pct,
       ROUND(STDDEV(log_ret)*100, 4) AS vol_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2) AS ann_vol_pct,
       ROUND(SKEW(log_ret), 3)       AS skewness,
       ROUND(KURTOSIS(log_ret), 3)   AS excess_kurtosis
FROM fa_db.market.returns
WHERE log_ret IS NOT NULL
  AND ticker NOT IN ('NSEI', 'XRP_USD')
GROUP BY ticker
ORDER BY vol_pct DESC;

SELECT a.ticker AS stock_1, b.ticker AS stock_2,
       ROUND(CORR(a.log_ret, b.log_ret), 3) AS correlation
FROM fa_db.market.returns a
JOIN fa_db.market.returns b ON a.trade_date = b.trade_date
WHERE a.ticker < b.ticker
  AND a.ticker NOT IN ('NSEI','XRP_USD') AND b.ticker NOT IN ('NSEI','XRP_USD')
  AND a.log_ret IS NOT NULL AND b.log_ret IS NOT NULL
GROUP BY a.ticker, b.ticker
ORDER BY correlation DESC;

SELECT * FROM (
  SELECT a.ticker AS stock, b.ticker AS other,
         CORR(a.log_ret, b.log_ret) AS c
  FROM fa_db.market.returns a
  JOIN fa_db.market.returns b ON a.trade_date = b.trade_date
  WHERE a.ticker NOT IN ('NSEI','XRP_USD') AND b.ticker NOT IN ('NSEI','XRP_USD')
    AND a.log_ret IS NOT NULL AND b.log_ret IS NOT NULL
  GROUP BY a.ticker, b.ticker
)
PIVOT (MAX(c) FOR other IN ('GAIL','HINDALCO','ITC','TATACONSUM','WIPRO'))
ORDER BY stock;

CREATE OR REPLACE VIEW fa_db.market.v_norm100 AS
SELECT ticker, trade_date,
       100 * close / FIRST_VALUE(close) OVER (PARTITION BY ticker ORDER BY trade_date) AS idx100
FROM fa_db.market.prices_aligned
WHERE ticker NOT IN ('NSEI','XRP_USD');
SELECT * FROM fa_db.market.v_norm100 ORDER BY ticker, trade_date;

SELECT trade_date, open, high, low, close
FROM fa_db.market.prices_clean
WHERE ticker = 'ITC' AND trade_date BETWEEN '2025-09-01' AND '2025-09-30'
ORDER BY trade_date;

SELECT ticker,
  ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret)*100, 3)            AS hist_var_pct_1d,
  ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret)*1000000, 0)        AS hist_var_inr_1d,
  ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret)*1000000*SQRT(10), 0) AS hist_var_inr_10d,
  ROUND((1.6449*STDDEV(log_ret) - AVG(log_ret))*100, 3)                           AS param_var_pct_1d,
  ROUND((1.6449*STDDEV(log_ret) - AVG(log_ret))*1000000, 0)                       AS param_var_inr_1d,
  ROUND((1.6449*STDDEV(log_ret) - AVG(log_ret))*1000000*SQRT(10), 0)              AS param_var_inr_10d
FROM fa_db.market.returns
WHERE log_ret IS NOT NULL AND ticker NOT IN ('NSEI','XRP_USD')
GROUP BY ticker
ORDER BY hist_var_inr_1d DESC;

WITH s AS (
  SELECT ticker, AVG(log_ret) m, STDDEV(log_ret) sd,
         PERCENTILE_CONT(0.01) WITHIN GROUP (ORDER BY log_ret) p01,
         PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) p05
  FROM fa_db.market.returns
  WHERE log_ret IS NOT NULL AND ticker NOT IN ('NSEI','XRP_USD')
  GROUP BY ticker)
SELECT s.ticker,
  ROUND(-s.p01*1000000, 0)                      AS hist_var99_inr_1d,
  ROUND((2.3263*s.sd - s.m)*1000000, 0)         AS param_var99_inr_1d,
  ROUND(-AVG(r.log_ret)*1000000, 0)             AS hist_es95_inr_1d
FROM s JOIN fa_db.market.returns r ON r.ticker = s.ticker AND r.log_ret <= s.p05
GROUP BY s.ticker, s.p01, s.sd, s.m
ORDER BY hist_var99_inr_1d DESC;

SELECT 0.03*0.30*1000000 AS el_base_inr,
       0.09*0.30*1000000 AS el_stressed_inr;

SELECT trade_date,
  MAX(IFF(ticker='GAIL',       log_ret, NULL)) AS GAIL,
  MAX(IFF(ticker='HINDALCO',   log_ret, NULL)) AS HINDALCO,
  MAX(IFF(ticker='ITC',        log_ret, NULL)) AS ITC,
  MAX(IFF(ticker='TATACONSUM', log_ret, NULL)) AS TATACONSUM,
  MAX(IFF(ticker='WIPRO',      log_ret, NULL)) AS WIPRO
FROM fa_db.market.returns
WHERE log_ret IS NOT NULL AND ticker NOT IN ('NSEI','XRP_USD')
GROUP BY trade_date
ORDER BY trade_date;

SELECT s.ticker,
       ROUND(REGR_SLOPE(s.log_ret, m.log_ret), 3) AS beta,
       ROUND(CORR(s.log_ret, m.log_ret), 3)       AS corr_with_nifty
FROM fa_db.market.returns s
JOIN fa_db.market.returns m ON s.trade_date = m.trade_date AND m.ticker = 'NSEI'
WHERE s.ticker NOT IN ('NSEI','XRP_USD') AND s.log_ret IS NOT NULL AND m.log_ret IS NOT NULL
GROUP BY s.ticker
ORDER BY beta DESC;

SELECT trade_date,
       STDDEV(log_ret) OVER (ORDER BY trade_date ROWS BETWEEN 29 PRECEDING AND CURRENT ROW)
         * SQRT(252) * 100 AS roll_vol_30_ann_pct
FROM fa_db.market.returns
WHERE ticker = 'GAIL' AND log_ret IS NOT NULL
QUALIFY ROW_NUMBER() OVER (ORDER BY trade_date) >= 30
ORDER BY trade_date;

SELECT trade_date, ROUND(log_ret*100, 2) AS ret_pct
FROM fa_db.market.returns
WHERE ticker = 'GAIL' AND log_ret IS NOT NULL
ORDER BY log_ret ASC LIMIT 5;

WITH st AS (
  SELECT ticker, AVG(log_ret) m, STDDEV(log_ret) s
  FROM fa_db.market.returns
  WHERE log_ret IS NOT NULL AND ticker NOT IN ('NSEI','XRP_USD')
  GROUP BY ticker)
SELECT r.ticker,
       COUNT(*) AS outlier_days,
       COUNT_IF(r.log_ret < x.m) AS down_days,
       COUNT_IF(r.log_ret > x.m) AS up_days
FROM fa_db.market.returns r JOIN st x ON r.ticker = x.ticker
WHERE r.log_ret IS NOT NULL AND ABS(r.log_ret - x.m) > 3 * x.s
GROUP BY r.ticker
ORDER BY outlier_days DESC;

WITH x AS (
  SELECT trade_date,
         LN(close / LAG(close) OVER (ORDER BY trade_date)) AS r
  FROM fa_db.market.prices_clean WHERE ticker = 'XRP_USD')
SELECT 'XRP full 365-day series' AS series, COUNT(r) AS n,
       ROUND(STDDEV(r)*100, 3)            AS daily_vol_pct,
       ROUND(STDDEV(r)*SQRT(365)*100, 1)  AS ann_vol_pct,
       ROUND(SKEW(r), 3)                  AS skewness,
       ROUND(KURTOSIS(r), 3)              AS excess_kurtosis
FROM x WHERE r IS NOT NULL
UNION ALL
SELECT 'XRP aligned (252-day)', COUNT(log_ret),
       ROUND(STDDEV(log_ret)*100, 3), ROUND(STDDEV(log_ret)*SQRT(252)*100, 1),
       ROUND(SKEW(log_ret), 3), ROUND(KURTOSIS(log_ret), 3)
FROM fa_db.market.returns WHERE ticker = 'XRP_USD' AND log_ret IS NOT NULL;

SELECT trade_date, ROUND(LN(close / LAG(close) OVER (ORDER BY trade_date))*100, 1) AS ret_pct
FROM fa_db.market.prices_clean WHERE ticker = 'XRP_USD'
QUALIFY ABS(ret_pct) > 15 ORDER BY ABS(ret_pct) DESC;