//+------------------------------------------------------------------+
//|                         FourCandleContractionBreakoutEA.mq5      |
//|  Four-candle H1 contraction breakout Expert Advisor for MT5.    |
//|                                                                  |
//|  Pattern (four completed H1 candles):                            |
//|    range[1] > range[2] > range[3] > range[4]                    |
//|  where candle 1 is the oldest/largest and candle 4 is the       |
//|  newest/smallest. Buy-stop and sell-stop orders are placed      |
//|  outside candle 4. The first fill cancels the other order.      |
//+------------------------------------------------------------------+
#property copyright "4CCB"
#property version   "1.00"
#property description "H1 four-candle contraction breakout EA with optional ATR entry buffer and OCO orders."

#include <Trade\Trade.mqh>

enum ENUM_4CCB_SL_METHOD
  {
   SL_SIGNAL_BODY = 0, // Opposite edge of candle 4's body
   SL_SIGNAL_WICK = 1  // Opposite wick of candle 4
  };

enum ENUM_4CCB_LOT_MODE
  {
   LOT_FIXED        = 0, // Fixed lot
   LOT_RISK_PERCENT = 1  // Percentage of account balance
  };

//--- pattern and entry ---------------------------------------------
input group                 "=== Pattern & Entry ==="
input bool                  InpAllowLongs       = true;       // Place buy-stop
input bool                  InpAllowShorts      = true;       // Place sell-stop
input bool                  InpUseAtrBuffer     = false;      // Add ATR buffer to entries
input int                   InpAtrPeriod        = 14;         // H1 ATR period
input double                InpAtrMultiplier    = 0.10;       // Entry buffer = H1 ATR x multiplier
input int                   InpExpiryH1Bars     = 1;          // Pending lifetime in H1 bars (0 = GTC)

//--- exits ---------------------------------------------------------
input group                 "=== Stop Loss & Take Profit ==="
input ENUM_4CCB_SL_METHOD   InpStopLossMethod  = SL_SIGNAL_WICK; // Initial stop method
input double                InpRiskReward      = 3.0;         // Take profit in R
input double                InpSlBufferPoints  = 0.0;         // Extra stop buffer in points

//--- sizing --------------------------------------------------------
input group                 "=== Position Sizing ==="
input ENUM_4CCB_LOT_MODE    InpLotMode         = LOT_FIXED;   // Position sizing mode
input double                InpFixedLot        = 0.10;        // Fixed lot size
input double                InpRiskPercent     = 1.0;         // Balance risk per order (%)

//--- execution -----------------------------------------------------
input group                 "=== Execution ==="
input bool                  InpEnableTrading   = false;        // Enable pending orders
input ulong                 InpMagic           = 20260910;    // Magic number
input ulong                 InpDeviationPoints = 20;          // Maximum deviation (points)
input double                InpMaxSpreadPoints = 0.0;         // Maximum spread (0 = disabled)

CTrade   g_trade;
int      g_atrHandle  = INVALID_HANDLE;
datetime g_lastH1Open = 0;

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpAtrPeriod < 1 || InpAtrMultiplier < 0.0 || InpExpiryH1Bars < 0)
     {
      Print("ATR period must be positive; ATR multiplier and expiry cannot be negative.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(InpRiskReward <= 0.0 || InpSlBufferPoints < 0.0)
     {
      Print("Risk/reward must be positive and the stop buffer cannot be negative.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(InpFixedLot <= 0.0 || InpRiskPercent <= 0.0)
     {
      Print("Fixed lot and risk percent must be positive.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(!InpAllowLongs && !InpAllowShorts)
     {
      Print("At least one trade direction must be enabled.");
      return(INIT_PARAMETERS_INCORRECT);
     }

   g_atrHandle = iATR(_Symbol, PERIOD_H1, InpAtrPeriod);
   if(g_atrHandle == INVALID_HANDLE)
     {
      Print("Could not create the H1 ATR handle. Error: ", GetLastError());
      return(INIT_FAILED);
     }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpDeviationPoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.SetAsyncMode(false);

   // Zero deliberately causes the latest closed H1 setup to be evaluated
   // on the first tick after the EA is attached.
   g_lastH1Open = 0;
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Cleanup                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_atrHandle != INVALID_HANDLE)
      IndicatorRelease(g_atrHandle);
  }

//+------------------------------------------------------------------+
//| Tick                                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   // Backup OCO enforcement in case an order fill transaction was missed
   // during a reconnect.
   if(HasOurPosition())
      CancelOurPendingOrders();

   datetime currentH1Open = iTime(_Symbol, PERIOD_H1, 0);
   if(currentH1Open <= 0 || currentH1Open == g_lastH1Open)
      return;

   g_lastH1Open = currentH1Open;
   CancelLocallyExpiredOrders(currentH1Open);
   EvaluateNewH1Bar(currentH1Open);
  }

//+------------------------------------------------------------------+
//| Cancel the unfilled side immediately after the first fill        |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;
   if(!HistoryDealSelect(trans.deal))
      return;

   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol)
      return;
   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic)
      return;

   ENUM_DEAL_ENTRY entryType = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entryType == DEAL_ENTRY_IN || entryType == DEAL_ENTRY_INOUT)
      CancelOurPendingOrders();
  }

//+------------------------------------------------------------------+
//| Evaluate the four latest completed H1 candles                    |
//+------------------------------------------------------------------+
void EvaluateNewH1Bar(const datetime currentH1Open)
  {
   if(Bars(_Symbol, PERIOD_H1) < InpAtrPeriod + 6)
      return;
   if(HasOurPosition() || HasOurPendingOrder())
      return;

   MqlRates bars[4];
   // CopyRates stores the oldest requested candle first in memory:
   // bars[0] = candle 1 (shift 4), bars[3] = candle 4 (shift 1).
   if(CopyRates(_Symbol, PERIOD_H1, 1, 4, bars) != 4)
     {
      Print("Could not copy the four completed H1 candles. Error: ", GetLastError());
      return;
     }

   double range1 = bars[0].high - bars[0].low;
   double range2 = bars[1].high - bars[1].low;
   double range3 = bars[2].high - bars[2].low;
   double range4 = bars[3].high - bars[3].low;

   // Strict contraction. Equal-sized adjacent candles do not qualify.
   if(!(range1 > range2 && range2 > range3 && range3 > range4))
      return;

   double atr = 0.0;
   if(InpUseAtrBuffer)
     {
      double atrValue[1];
      if(CopyBuffer(g_atrHandle, 0, 1, 1, atrValue) != 1 || atrValue[0] <= 0.0)
        {
         Print("Could not read the closed-bar H1 ATR value. Setup skipped.");
         return;
        }
      atr = atrValue[0];
     }

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
      return;

   double spreadPoints = (tick.ask - tick.bid) / _Point;
   if(InpMaxSpreadPoints > 0.0 && spreadPoints > InpMaxSpreadPoints)
     {
      PrintFormat("4CCB setup skipped: spread %.1f points exceeds %.1f.",
                  spreadPoints, InpMaxSpreadPoints);
      return;
     }

   const MqlRates signal = bars[3];
   double entryBuffer = InpUseAtrBuffer ? atr * InpAtrMultiplier : 0.0;
   double stopBuffer  = InpSlBufferPoints * _Point;

   double buyEntry = NormalizePriceUp(signal.high + entryBuffer);
   double sellEntry = NormalizePriceDown(signal.low - entryBuffer);

   double bodyLow  = MathMin(signal.open, signal.close);
   double bodyHigh = MathMax(signal.open, signal.close);
   double buyStopBase  = (InpStopLossMethod == SL_SIGNAL_BODY ? bodyLow : signal.low);
   double sellStopBase = (InpStopLossMethod == SL_SIGNAL_BODY ? bodyHigh : signal.high);
   double buySL  = NormalizePriceDown(buyStopBase - stopBuffer);
   double sellSL = NormalizePriceUp(sellStopBase + stopBuffer);

   bool buyValid  = InpAllowLongs  && ValidatePendingSide(true, buyEntry, buySL, tick);
   bool sellValid = InpAllowShorts && ValidatePendingSide(false, sellEntry, sellSL, tick);
   bool pairedOco = InpAllowLongs && InpAllowShorts;

   if(!buyValid && !sellValid)
     {
      Print("4CCB pattern found, but neither pending order satisfies current broker distance rules.");
      return;
     }

   // If both directions are enabled, never silently convert a straddle into a
   // directional order because one side was already crossed or is too close.
   if(pairedOco && (!buyValid || !sellValid))
     {
      Print("4CCB pattern found, but one side is no longer legal; paired setup skipped.");
      return;
     }

   if(!InpEnableTrading)
     {
      PrintFormat("4CCB signal at %s | buy %.5f SL %.5f | sell %.5f SL %.5f",
                  TimeToString(signal.time), buyEntry, buySL, sellEntry, sellSL);
      return;
     }

   ENUM_ORDER_TYPE_TIME timeType = ORDER_TIME_GTC;
   datetime expiration = 0;
   if(InpExpiryH1Bars > 0)
     {
      expiration = currentH1Open + (datetime)(InpExpiryH1Bars * PeriodSeconds(PERIOD_H1));
      long expirationModes = SymbolInfoInteger(_Symbol, SYMBOL_EXPIRATION_MODE);
      if((expirationModes & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED)
         timeType = ORDER_TIME_SPECIFIED;
      else
         Print("Broker does not support specified expiry; EA will cancel the orders on the target H1 bar.");
     }

   bool buyPlaced = false;
   bool sellPlaced = false;

   if(buyValid)
     {
      double buyRisk = buyEntry - buySL;
      double buyTP   = NormalizePriceUp(buyEntry + buyRisk * InpRiskReward);
      double buyLots = CalculateVolume(true, buyEntry, buySL);
      if(buyLots > 0.0)
        {
         buyPlaced = g_trade.BuyStop(buyLots, buyEntry, _Symbol, buySL, buyTP,
                                     timeType, expiration, "4CCB BUY");
         if(!buyPlaced)
            PrintTradeError("Buy-stop");
        }
     }

   // A very fast market can fill the buy between the two synchronous calls.
   if(sellValid && (!pairedOco || buyPlaced) && !HasOurPosition())
     {
      double sellRisk = sellSL - sellEntry;
      double sellTP   = NormalizePriceDown(sellEntry - sellRisk * InpRiskReward);
      double sellLots = CalculateVolume(false, sellEntry, sellSL);
      if(sellLots > 0.0)
        {
         sellPlaced = g_trade.SellStop(sellLots, sellEntry, _Symbol, sellSL, sellTP,
                                       timeType, expiration, "4CCB SELL");
         if(!sellPlaced)
            PrintTradeError("Sell-stop");
        }
     }

   // CTrade calls are not atomic. If the second half of a requested pair fails,
   // remove the first half instead of leaving an accidental one-way order.
   if(pairedOco && buyPlaced && !sellPlaced && !HasOurPosition())
     {
      Print("Sell-stop was not placed; cancelling the unmatched buy-stop.");
      CancelOurPendingOrders();
      buyPlaced = false;
     }

   if(buyPlaced || sellPlaced)
      PrintFormat("4CCB orders placed from H1 candle ending %s | ATR buffer %.5f | expiry %s",
                  TimeToString(currentH1Open), entryBuffer,
                  (InpExpiryH1Bars == 0 ? "GTC" : TimeToString(expiration)));
  }

//+------------------------------------------------------------------+
//| Confirm entry and SL are legal for the symbol                    |
//+------------------------------------------------------------------+
bool ValidatePendingSide(const bool isBuy,
                         const double entry,
                         const double stop,
                         const MqlTick &tick)
  {
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0)
      tickSize = _Point;

   double minimumDistance = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   // At least one tick of separation also prevents zero-risk orders on symbols
   // whose advertised stops level is zero.
   minimumDistance = MathMax(minimumDistance, tickSize);

   if(isBuy)
     {
      if(entry < tick.ask + minimumDistance || stop >= entry - minimumDistance)
         return(false);
     }
   else
     {
      if(entry > tick.bid - minimumDistance || stop <= entry + minimumDistance)
         return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Fixed-lot or risk-based volume                                   |
//+------------------------------------------------------------------+
double CalculateVolume(const bool isBuy, const double entry, const double stop)
  {
   if(InpLotMode == LOT_FIXED)
      return(NormalizeVolume(InpFixedLot, false));

   double moneyAtRisk = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double oneLotProfit = 0.0;
   ENUM_ORDER_TYPE marketType = isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;

   if(moneyAtRisk <= 0.0 ||
      !OrderCalcProfit(marketType, _Symbol, 1.0, entry, stop, oneLotProfit) ||
      MathAbs(oneLotProfit) <= 0.0)
     {
      Print("Risk-based volume could not be calculated for this order.");
      return(0.0);
     }

   double rawVolume = moneyAtRisk / MathAbs(oneLotProfit);
   return(NormalizeVolume(rawVolume, true));
  }

//+------------------------------------------------------------------+
//| Normalize volume to the broker's step                            |
//+------------------------------------------------------------------+
double NormalizeVolume(const double requested, const bool rejectBelowMinimum)
  {
   double minimum = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maximum = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(minimum <= 0.0 || maximum <= 0.0 || step <= 0.0)
      return(0.0);

   if(rejectBelowMinimum && requested < minimum)
     {
      PrintFormat("Calculated volume %.8f is below the broker minimum %.8f; order skipped.",
                  requested, minimum);
      return(0.0);
     }

   double bounded = MathMax(minimum, MathMin(maximum, requested));
   double volume  = MathFloor((bounded + 1e-12) / step) * step;
   volume = MathMax(minimum, MathMin(maximum, volume));
   return(NormalizeDouble(volume, 8));
  }

//+------------------------------------------------------------------+
//| Price normalization                                              |
//+------------------------------------------------------------------+
double NormalizePriceUp(const double price)
  {
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0)
      tickSize = _Point;
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   return(NormalizeDouble(MathCeil(price / tickSize - 1e-10) * tickSize, digits));
  }

double NormalizePriceDown(const double price)
  {
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0)
      tickSize = _Point;
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   return(NormalizeDouble(MathFloor(price / tickSize + 1e-10) * tickSize, digits));
  }

//+------------------------------------------------------------------+
//| Exposure queries                                                 |
//+------------------------------------------------------------------+
bool HasOurPosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; --i)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         return(true);
     }
   return(false);
  }

bool HasOurPendingOrder()
  {
   for(int i = OrdersTotal() - 1; i >= 0; --i)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
         return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| OCO cancellation                                                 |
//+------------------------------------------------------------------+
void CancelOurPendingOrders()
  {
   for(int i = OrdersTotal() - 1; i >= 0; --i)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol ||
         (ulong)OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;

      ENUM_ORDER_TYPE type = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(type != ORDER_TYPE_BUY_STOP && type != ORDER_TYPE_SELL_STOP &&
         type != ORDER_TYPE_BUY_STOP_LIMIT && type != ORDER_TYPE_SELL_STOP_LIMIT)
         continue;

      if(!g_trade.OrderDelete(ticket))
         PrintFormat("Could not cancel OCO order %I64u. Retcode %u: %s",
                     ticket, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Local expiry fallback for symbols that only accept GTC orders    |
//+------------------------------------------------------------------+
void CancelLocallyExpiredOrders(const datetime currentH1Open)
  {
   if(InpExpiryH1Bars <= 0)
      return;

   int h1Seconds = PeriodSeconds(PERIOD_H1);
   for(int i = OrdersTotal() - 1; i >= 0; --i)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol ||
         (ulong)OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;

      ENUM_ORDER_TYPE type = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(type != ORDER_TYPE_BUY_STOP && type != ORDER_TYPE_SELL_STOP)
         continue;

      datetime setupTime = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      datetime setupH1Open = (datetime)(((long)setupTime / h1Seconds) * h1Seconds);
      datetime localExpiry = setupH1Open + (datetime)(InpExpiryH1Bars * h1Seconds);
      if(currentH1Open >= localExpiry && !g_trade.OrderDelete(ticket))
         PrintFormat("Could not locally expire order %I64u. Retcode %u: %s",
                     ticket, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Consistent trade failure message                                 |
//+------------------------------------------------------------------+
void PrintTradeError(const string action)
  {
   PrintFormat("%s failed. Retcode %u: %s",
               action, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
  }
//+------------------------------------------------------------------+
