# Systematic Trading Projects

A small portfolio of TradingView and MetaTrader 5 prototypes focused on translating chart patterns into explicit rules.

| Project | Platform | Implementation |
| --- | --- | --- |
| Four-Candle Contraction Breakout | TradingView, Pine Script v6 | Identifies four completed H1 candles with successively narrower ranges and plots breakout levels with an optional ATR buffer. |
| Four-Candle Contraction Breakout EA | MetaTrader 5, MQL5 | Implements paired pending entries with opposite-order cancellation, configurable stop and target logic, and fixed-lot or risk-based sizing. Order placement is disabled by default in this portfolio copy. |
| One-Candle Momentum Continuation | TradingView, Pine Script v6 | Combines EMA trend filters, an ATR-normalized momentum threshold, and a one-candle pullback and breakout window. |

Open the Pine files in TradingView's Pine Editor to inspect the indicators. Open the MQL5 source in MetaEditor and compile it before running it in Strategy Tester. These are research prototypes. This repository reports no trading performance.
