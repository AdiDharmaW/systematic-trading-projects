# Systematic Trading Projects

A small portfolio of TradingView and MetaTrader 5 prototypes focused on translating chart patterns into explicit rules.

| Project | Platform | Implementation |
| --- | --- | --- |
| C4E (Consolidate 4 Expansion) | TradingView, Pine Script v6 | Identifies four completed H1 candles with successively narrower ranges and plots breakout levels with an optional ATR buffer. |
| C4E Expert Advisor | MetaTrader 5, MQL5 | Implements paired pending entries with opposite-order cancellation, configurable stop and target logic, and fixed-lot or risk-based sizing. Order placement is disabled by default in this portfolio copy. |
| One-Candle Momentum Continuation | TradingView, Pine Script v6 | Combines EMA trend filters, an ATR-normalized momentum threshold, and a one-candle pullback and breakout window. |
| Aurum Pulse M3 v1.02 | MetaTrader 5, MQL5 | Long-only XAUUSD three-minute prototype using an ATR-filtered impulse, shallow retracement and confirmation break. Includes percentage-based sizing and trailing stops. |

C4E was previously called 4CCB. The existing filenames use the earlier Four-Candle Contraction Breakout name. Both Expert Advisors ship with trading disabled by default. Enable `InpEnableTrading` in Strategy Tester to simulate orders.

Open the Pine files in TradingView's Pine Editor to inspect the indicators. Open the MQL5 source in MetaEditor and compile it before running it in Strategy Tester. These are research prototypes. This repository reports no trading performance.
