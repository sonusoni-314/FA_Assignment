# FA (BCB701) CCA - Sonu Soni (1BY23CB053), R = 53
# Python used for the charts and the 50,000-portfolio simulation (Part F).
# Input: all_prices.csv (same data loaded into Snowflake). Output: figs/*.png
# Run: python CCA_R53_charts_and_portfolio.py   (needs pandas, numpy, scipy, matplotlib)

import pandas as pd, numpy as np, matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
from scipy import stats
import os; os.makedirs("figs", exist_ok=True)
plt.rcParams.update({"figure.dpi": 150, "axes.grid": True, "grid.alpha": .3, "font.size": 9})

a = pd.read_csv('all_prices.csv'); a['trade_date'] = pd.to_datetime(a.trade_date)

# Corporate action (same rule as the Snowflake CORP_ACTIONS table):
# Tata Motors demerger, ex-date 14-Oct-2025. Yahoo does not adjust for it, so prices
# before the ex-date are scaled by factor = open(14-Oct) / close(13-Oct).
t = a[a.ticker == 'TATAMOTORS'].set_index('trade_date')
f = t.loc['2025-10-14', 'open'] / t.loc['2025-10-13', 'close']
m = (a.ticker == 'TATAMOTORS') & (a.trade_date < '2025-10-14')
for c in ['open', 'high', 'low', 'close']:
    a.loc[m, c] *= f

S = ["BAJFINANCE", "DABUR", "DIVISLAB", "MARICO", "TATAMOTORS"]; RF, CAP, TD = .063, .45, 248
cal = sorted(a[a.ticker != 'ETH_USD'].trade_date.unique())
P = a.pivot(index='trade_date', columns='ticker', values='close').reindex(cal).ffill(); R = np.log(P / P.shift(1))
x = a[a.ticker == 'ETH_USD'].set_index('trade_date').close; xr = np.log(x / x.shift(1)).dropna()
FOOT = "Sonu Soni" · USN 1BY23CB053 · FA (BCB701) CCA"

def save(fig, n):
    fig.text(.99, .005, FOOT, ha='right', fontsize=6, color='grey'); fig.tight_layout(rect=(0, .02, 1, 1)); fig.savefig(f'figs/{n}.png'); plt.close(fig)

# D1 base-100
N = P / P.iloc[0] * 100
fig, ax = plt.subplots(figsize=(10, 5))
for s in S: ax.plot(N.index, N[s], lw=1.3, label=f"{s} ({N[s].iloc[-1]:.0f})")
ax.plot(N.index, N.NSEI, lw=2, color='k', ls='--', label=f"NIFTY 50 ({N.NSEI.iloc[-1]:.0f})"); ax.axhline(100, color='grey', lw=.8)
ax.set_title("Normalised price (base = 100 on 1-Nov-2022), Nov 2022 – Oct 2025 (Tata Motors demerger-adjusted)")
ax.set_xlabel("Date"); ax.set_ylabel("Index value (start = 100)"); ax.legend(title="Ticker (value at end)", fontsize=8); save(fig, 'D1_base100')

# D2 heatmap
C = R[S].corr(); fig, ax = plt.subplots(figsize=(6.2, 5.2)); im = ax.imshow(C.values, cmap='RdBu_r', vmin=-1, vmax=1)
ax.set_xticks(range(5)); ax.set_xticklabels(S, rotation=45, ha='right'); ax.set_yticks(range(5)); ax.set_yticklabels(S); ax.grid(False)
for i in range(5):
    for j in range(5): ax.text(j, i, f"{C.values[i, j]:.2f}", ha='center', va='center', color='white' if abs(C.values[i, j]) > .6 else 'black')
fig.colorbar(im, label="Correlation of daily log returns"); ax.set_title("Correlation matrix of daily returns"); save(fig, 'D2_corr_heatmap')

# D3 candlestick: DIVISLAB, February 2023
cd = a[(a.ticker == 'DIVISLAB') & (a.trade_date >= '2023-02-01') & (a.trade_date <= '2023-02-28')].reset_index(drop=True)
fig, (ax, av) = plt.subplots(2, 1, figsize=(10, 6), sharex=True, gridspec_kw={'height_ratios': [3, 1]})
for i, r in cd.iterrows():
    c = '#2e7d32' if r.close >= r.open else '#c62828'; ax.vlines(i, r.low, r.high, color=c, lw=1)
    ax.bar(i, max(abs(r.close - r.open), .5), bottom=min(r.open, r.close), width=.6, color=c); av.bar(i, r.volume / 1e6, width=.6, color=c)
ax.set_title("DIVISLAB daily candlestick, February 2023 (green = up day, red = down day)"); ax.set_ylabel("Price (₹, adjusted)")
av.set_ylabel("Volume (mn)"); av.set_xticks(range(len(cd))); av.set_xticklabels(cd.trade_date.dt.strftime('%d-%b'), rotation=60); av.set_xlabel("Trading day"); save(fig, 'D3_candlestick')

# F1 random portfolios
mu = R[S].mean() * TD; cov = R[S].cov() * TD; rng = np.random.default_rng(53)
W = rng.dirichlet(np.ones(5), 300000); W = W[W.max(1) <= CAP][:50000]
pr = W @ mu.values; pv = np.sqrt(np.einsum('ij,jk,ik->i', W, cov.values, W)); sh = (pr - RF) / pv; iMV, iMS = pv.argmin(), sh.argmax()
print("Min-variance:", dict(zip(S, (W[iMV] * 100).round(1))), "ret", round(pr[iMV] * 100, 2), "risk", round(pv[iMV] * 100, 2))
print("Max-Sharpe  :", dict(zip(S, (W[iMS] * 100).round(1))), "ret", round(pr[iMS] * 100, 2), "risk", round(pv[iMS] * 100, 2), "SR", round(sh[iMS], 3))
fig, ax = plt.subplots(figsize=(9, 6)); sc = ax.scatter(pv * 100, pr * 100, c=sh, s=2, cmap='viridis'); fig.colorbar(sc, label="Sharpe ratio (Rf = 6.3%)")
ax.scatter(pv[iMV] * 100, pr[iMV] * 100, marker='*', s=300, c='blue', edgecolor='k', label=f"Minimum variance (σ {pv[iMV] * 100:.1f}%)", zorder=5)
ax.scatter(pv[iMS] * 100, pr[iMS] * 100, marker='*', s=300, c='red', edgecolor='k', label=f"Maximum Sharpe (SR {sh[iMS]:.2f})", zorder=5)
for s in S:
    v = np.sqrt(cov.loc[s, s]) * 100; mm = mu[s] * 100; ax.scatter(v, mm, marker='x', c='k'); ax.annotate(s, (v, mm), fontsize=8, xytext=(4, 4), textcoords='offset points')
ax.set_title(f"{len(W):,} random long-only portfolios (max weight 45%)"); ax.set_xlim(right=np.sqrt(np.diag(cov.values)).max() * 100 * 1.12); ax.set_xlabel("Annualised risk σ (%)"); ax.set_ylabel("Annualised return (%)"); ax.legend(loc='lower right'); save(fig, 'F1_frontier')

# F2 rolling volatility: TATAMOTORS vs NIFTY
rv = R.TATAMOTORS.dropna().rolling(30).std() * np.sqrt(TD) * 100; rvn = R.NSEI.dropna().rolling(30).std() * np.sqrt(TD) * 100
fig, ax = plt.subplots(figsize=(10, 4.3)); ax.plot(rv.index, rv, color='#c62828', label='TATAMOTORS'); ax.plot(rvn.index, rvn, color='k', lw=1, label='NIFTY 50')
ax.axhline(rv.median(), ls=':', color='#c62828', label=f"TATAMOTORS median ({rv.median():.0f}%)")
ax.set_title("30-day rolling volatility (annualised), TATAMOTORS vs NIFTY 50"); ax.set_xlabel("Date"); ax.set_ylabel("Annualised volatility (%)"); ax.legend(); save(fig, 'F2_rolling_vol')

# C1 distributions
fig, axes = plt.subplots(2, 3, figsize=(12, 6.5))
for ax, s in zip(axes.flat, S + ['ETH_USD']):
    v = xr if s == 'ETH_USD' else R[s].dropna(); ax.hist(v * 100, bins=80, density=True, alpha=.6, color='#1565c0')
    g = np.linspace(v.min(), v.max(), 300); ax.plot(g * 100, stats.norm.pdf(g, v.mean(), v.std()) / 100, 'r', lw=1.2, label='Normal fit')
    ax.set_title(f"{s} (excess kurtosis {v.kurt():.1f})", fontsize=9); ax.set_xlabel("Daily log return (%)"); ax.set_ylabel("Density")
axes.flat[0].legend(); fig.suptitle("Daily returns vs a normal curve with the same mean and SD"); save(fig, 'C1_distributions')

# G1 crypto vs stocks
comp = pd.DataFrame({s: {'vol': R[s].std() * np.sqrt(TD) * 100, 'k': R[s].kurt()} for s in S}); comp['ETH_USD'] = {'vol': xr.std() * np.sqrt(365) * 100, 'k': xr.kurt()}; comp = comp.T.sort_values('vol')
fig, (a1, a2) = plt.subplots(1, 2, figsize=(11, 4)); cols = ['#f9a825' if i == 'ETH_USD' else '#1565c0' for i in comp.index]
a1.barh(comp.index, comp.vol, color=cols); a1.set_xlabel("Annualised volatility (%)"); a1.set_title("Volatility")
a2.barh(comp.index, comp.k, color=cols); a2.set_xlabel("Excess kurtosis (normal = 0)"); a2.set_title("Tail fatness")
fig.suptitle("ETH-USD vs the five stocks"); save(fig, 'G1_crypto_vs_stocks')
print("charts written to figs/")
