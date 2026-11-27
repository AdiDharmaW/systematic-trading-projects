//+------------------------------------------------------------------+
//| Aurum Pulse M3 - Demo Forward Test                               |
//| XAUUSD Three-Candle Momentum Breakout                            |
//| Frozen configuration: ATR 0.60, Buffer 6%, Risk 1%               |
//+------------------------------------------------------------------+
#property strict
#property version   "1.02"
#property description "Aurum Pulse M3 Demo Forward Test"
#property description "Long-only XAUUSD M3 impulse-pullback breakout EA"

#include <Trade/Trade.mqh>

CTrade Trade;

//====================================================================
// INPUTS
//====================================================================

input group "Aurum Pulse M3"
input bool            InpEnableTrading   = false; // Enable order placement and management
input string          InpSymbol          = "XAUUSD";
input ENUM_TIMEFRAMES InpSignalTimeframe = PERIOD_M3;
input ulong           InpMagicNumber     = 26100204;
input int             InpDeviationPoints = 2;

input group "Monthly Filters"
input bool InpTradeInFebruary = false;
input bool InpTradeInMarch    = false;

input group "Impulse Candle"
input int    InpATRPeriod          = 14;
input double InpImpulseMinimumATR  = 0.60;
input double InpImpulseMinimumBody = 0.40;

input group "Small Retracement"
input double InpMaximumRetracementRange = 0.35;
input double InpMaximumRetracementDepth = 0.70;

input group "Confirmation and Entry"
input bool   InpRequireCloseBeyondRetracement = true;
input double InpEntryBufferPercent            = 6.00;
input int    InpPendingExpiryBars              = 3;

input group "Initial Stop Loss"
input double InpStopRetracementPercent = 75.00;

input group "Percentage Risk"
input double InpRiskPercent = 1.00;

input group "Momentum Trailing Stop"
input bool   InpUseTrailingStop    = true;
input double InpTrailActivationR   = 0.50;
input double InpMinimumTrailPoints = 10.00;

input group "Display and Diagnostics"
input bool InpDrawLevels      = true;
input bool InpPrintDiagnostic = true;

//====================================================================
// RUNTIME STATE
//====================================================================

datetime g_LastBarTime = 0;

double g_InitialRisk       = 0.0;
double g_TrailDistance     = 0.0;
double g_InitialVolume     = 0.0;
double g_HighestSinceEntry = 0.0;

//====================================================================
// LOGGING
//====================================================================

void LogMessage(string message)
{
   if(InpPrintDiagnostic)
      Print("Aurum Pulse M3 | ", message);
}

//====================================================================
// PERSISTENT STATE
//====================================================================

string StateKey(string suffix)
{
   string magicText =
      IntegerToString((long)InpMagicNumber);

   return "AurumPulse." +
          InpSymbol + "." +
          magicText + "." +
          suffix;
}

void SaveState()
{
   GlobalVariableSet(
      StateKey("InitialRisk"),
      g_InitialRisk
   );

   GlobalVariableSet(
      StateKey("TrailDistance"),
      g_TrailDistance
   );

   GlobalVariableSet(
      StateKey("InitialVolume"),
      g_InitialVolume
   );
}

void LoadState()
{
   if(GlobalVariableCheck(StateKey("InitialRisk")))
   {
      g_InitialRisk =
         GlobalVariableGet(StateKey("InitialRisk"));
   }

   if(GlobalVariableCheck(StateKey("TrailDistance")))
   {
      g_TrailDistance =
         GlobalVariableGet(StateKey("TrailDistance"));
   }

   if(GlobalVariableCheck(StateKey("InitialVolume")))
   {
      g_InitialVolume =
         GlobalVariableGet(StateKey("InitialVolume"));
   }
}

void ClearState()
{
   if(GlobalVariableCheck(StateKey("InitialRisk")))
      GlobalVariableDel(StateKey("InitialRisk"));

   if(GlobalVariableCheck(StateKey("TrailDistance")))
      GlobalVariableDel(StateKey("TrailDistance"));

   if(GlobalVariableCheck(StateKey("InitialVolume")))
      GlobalVariableDel(StateKey("InitialVolume"));

   g_InitialRisk       = 0.0;
   g_TrailDistance     = 0.0;
   g_InitialVolume     = 0.0;
   g_HighestSinceEntry = 0.0;
}

//====================================================================
// PRICE HELPERS
//====================================================================

double NormalizePrice(double price)
{
   int digits = (int)SymbolInfoInteger(
      InpSymbol,
      SYMBOL_DIGITS
   );

   return NormalizeDouble(price, digits);
}

int GetVolumeDigits()
{
   double step = SymbolInfoDouble(
      InpSymbol,
      SYMBOL_VOLUME_STEP
   );

   if(step >= 1.0)
      return 0;

   if(step >= 0.1)
      return 1;

   if(step >= 0.01)
      return 2;

   return 3;
}

double NormalizePositionVolume(double rawVolume)
{
   double minimum = SymbolInfoDouble(
      InpSymbol,
      SYMBOL_VOLUME_MIN
   );

   double maximum = SymbolInfoDouble(
      InpSymbol,
      SYMBOL_VOLUME_MAX
   );

   double step = SymbolInfoDouble(
      InpSymbol,
      SYMBOL_VOLUME_STEP
   );

   if(step <= 0.0)
      step = 0.01;

   // Do not round up to the broker minimum because that could exceed
   // the configured account risk.
   if(rawVolume < minimum)
      return 0.0;

   double volume =
      MathFloor(rawVolume / step) * step;

   volume = MathMin(volume, maximum);

   return NormalizeDouble(
      volume,
      GetVolumeDigits()
   );
}

//====================================================================
// ATR CALCULATION
//====================================================================

double CalculateATR(int period, int shift = 1)
{
   MqlRates rates[];
   ArraySetAsSeries(rates, true);

   int copied = CopyRates(
      InpSymbol,
      InpSignalTimeframe,
      shift,
      period + 1,
      rates
   );

   if(copied < period + 1)
      return 0.0;

   double totalTrueRange = 0.0;

   for(int i = 0; i < period; i++)
   {
      double previousClose =
         rates[i + 1].close;

      double highLow =
         rates[i].high - rates[i].low;

      double highPreviousClose =
         MathAbs(
            rates[i].high -
            previousClose
         );

      double lowPreviousClose =
         MathAbs(
            rates[i].low -
            previousClose
         );

      double trueRange =
         MathMax(
            highLow,
            MathMax(
               highPreviousClose,
               lowPreviousClose
            )
         );

      totalTrueRange += trueRange;
   }

   return totalTrueRange / period;
}

//====================================================================
// MONTH FILTER
//====================================================================

bool IsMonthAllowed(datetime signalTime)
{
   MqlDateTime date;
   TimeToStruct(signalTime, date);

   if(date.mon == 2 &&
      !InpTradeInFebruary)
   {
      return false;
   }

   if(date.mon == 3 &&
      !InpTradeInMarch)
   {
      return false;
   }

   return true;
}

//====================================================================
// POSITION DETECTION
//====================================================================

bool SelectStrategyPosition(
   ulong &positionTicket
)
{
   positionTicket = 0;

   for(int i = PositionsTotal() - 1;
       i >= 0;
       i--)
   {
      ulong ticket =
         PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(PositionGetString(POSITION_SYMBOL) !=
         InpSymbol)
      {
         continue;
      }

      if((ulong)PositionGetInteger(
            POSITION_MAGIC
         ) != InpMagicNumber)
      {
         continue;
      }

      ENUM_POSITION_TYPE positionType =
         (ENUM_POSITION_TYPE)
         PositionGetInteger(
            POSITION_TYPE
         );

      if(positionType != POSITION_TYPE_BUY)
         continue;

      positionTicket = ticket;
      return true;
   }

   return false;
}

//====================================================================
// PENDING-ORDER DETECTION
//====================================================================

bool HasStrategyPendingOrder()
{
   for(int i = OrdersTotal() - 1;
       i >= 0;
       i--)
   {
      ulong ticket =
         OrderGetTicket(i);

      if(ticket == 0)
         continue;

      if(OrderGetString(ORDER_SYMBOL) !=
         InpSymbol)
      {
         continue;
      }

      if((ulong)OrderGetInteger(
            ORDER_MAGIC
         ) != InpMagicNumber)
      {
         continue;
      }

      ENUM_ORDER_TYPE orderType =
         (ENUM_ORDER_TYPE)
         OrderGetInteger(
            ORDER_TYPE
         );

      if(orderType == ORDER_TYPE_BUY_STOP ||
         orderType == ORDER_TYPE_BUY_STOP_LIMIT)
      {
         return true;
      }
   }

   return false;
}

bool HasStrategyExposure()
{
   ulong positionTicket = 0;

   if(SelectStrategyPosition(positionTicket))
      return true;

   if(HasStrategyPendingOrder())
      return true;

   return false;
}

//====================================================================
// PENDING-ORDER CANCELLATION
//====================================================================

void CancelStrategyPendingOrders()
{
   for(int i = OrdersTotal() - 1;
       i >= 0;
       i--)
   {
      ulong ticket =
         OrderGetTicket(i);

      if(ticket == 0)
         continue;

      if(OrderGetString(ORDER_SYMBOL) !=
         InpSymbol)
      {
         continue;
      }

      if((ulong)OrderGetInteger(
            ORDER_MAGIC
         ) != InpMagicNumber)
      {
         continue;
      }

      ENUM_ORDER_TYPE orderType =
         (ENUM_ORDER_TYPE)
         OrderGetInteger(
            ORDER_TYPE
         );

      if(orderType != ORDER_TYPE_BUY_STOP &&
         orderType != ORDER_TYPE_BUY_STOP_LIMIT)
      {
         continue;
      }

      if(Trade.OrderDelete(ticket))
      {
         LogMessage(
            "Pending order cancelled because the month is blocked."
         );
      }
      else
      {
         LogMessage(
            "Pending-order cancellation failed: " +
            Trade.ResultRetcodeDescription()
         );
      }
   }
}

//====================================================================
// RISK-BASED POSITION SIZE
//====================================================================

double CalculateRiskVolume(
   double entryPrice,
   double stopPrice
)
{
   double equity =
      AccountInfoDouble(
         ACCOUNT_EQUITY
      );

   double riskMoney =
      equity *
      InpRiskPercent /
      100.0;

   if(riskMoney <= 0.0)
      return 0.0;

   double oneLotLoss = 0.0;

   bool calculated =
      OrderCalcProfit(
         ORDER_TYPE_BUY,
         InpSymbol,
         1.0,
         entryPrice,
         stopPrice,
         oneLotLoss
      );

   if(!calculated)
   {
      LogMessage(
         "OrderCalcProfit failed while calculating position size."
      );

      return 0.0;
   }

   oneLotLoss =
      MathAbs(oneLotLoss);

   if(oneLotLoss <= 0.0)
      return 0.0;

   double rawVolume =
      riskMoney /
      oneLotLoss;

   double normalizedVolume =
      NormalizePositionVolume(
         rawVolume
      );

   if(normalizedVolume <= 0.0)
   {
      LogMessage(
         "Required volume is below the broker minimum. " +
         "Trade skipped to avoid exceeding configured risk."
      );
   }

   return normalizedVolume;
}

//====================================================================
// CHART LEVELS
//====================================================================

void DrawLevel(
   string objectName,
   double price,
   color lineColor
)
{
   if(!InpDrawLevels ||
      price <= 0.0)
   {
      return;
   }

   if(ObjectFind(0, objectName) < 0)
   {
      bool created =
         ObjectCreate(
            0,
            objectName,
            OBJ_HLINE,
            0,
            0,
            price
         );

      if(!created)
         return;
   }

   ObjectSetDouble(
      0,
      objectName,
      OBJPROP_PRICE,
      price
   );

   ObjectSetInteger(
      0,
      objectName,
      OBJPROP_COLOR,
      lineColor
   );

   ObjectSetInteger(
      0,
      objectName,
      OBJPROP_STYLE,
      STYLE_DASH
   );

   ObjectSetInteger(
      0,
      objectName,
      OBJPROP_WIDTH,
      1
   );
}

//====================================================================
// LONG ENTRY PATTERN
//====================================================================

void EvaluateLongPattern()
{
   if(HasStrategyExposure())
      return;

   MqlRates candles[];
   ArraySetAsSeries(candles, true);

   int requiredBars =
      InpATRPeriod + 5;

   int copied = CopyRates(
      InpSymbol,
      InpSignalTimeframe,
      1,
      requiredBars,
      candles
   );

   if(copied < requiredBars)
      return;

   // candles[2] = bullish impulse
   // candles[1] = small bearish retracement
   // candles[0] = bullish continuation

   MqlRates continuation =
      candles[0];

   MqlRates retracement =
      candles[1];

   MqlRates impulse =
      candles[2];

   if(!IsMonthAllowed(
         continuation.time
      ))
   {
      LogMessage(
         "Signal ignored because the month is blocked."
      );

      return;
   }

   double impulseRange =
      impulse.high -
      impulse.low;

   double impulseBody =
      impulse.close -
      impulse.open;

   double retracementRange =
      retracement.high -
      retracement.low;

   double continuationRange =
      continuation.high -
      continuation.low;

   if(impulseRange <= 0.0 ||
      retracementRange <= 0.0 ||
      continuationRange <= 0.0)
   {
      return;
   }

   double atr =
      CalculateATR(
         InpATRPeriod,
         1
      );

   if(atr <= 0.0)
      return;

   //===============================================================
   // 1. Bullish impulse
   //===============================================================

   bool bullishImpulse =
      impulse.close >
      impulse.open;

   bool impulseLargeEnough =
      impulseRange >=
      atr *
      InpImpulseMinimumATR;

   bool impulseBodyStrongEnough =
      impulseBody /
      impulseRange >=
      InpImpulseMinimumBody;

   if(!bullishImpulse ||
      !impulseLargeEnough ||
      !impulseBodyStrongEnough)
   {
      return;
   }

   //===============================================================
   // 2. Small bearish retracement
   //===============================================================

   bool bearishRetracement =
      retracement.close <
      retracement.open;

   bool retracementSmallEnough =
      retracementRange <=
      impulseRange *
      InpMaximumRetracementRange;

   double maximumAllowedPullback =
      impulse.high -
      impulseRange *
      InpMaximumRetracementDepth;

   bool retracementShallowEnough =
      retracement.low >=
      maximumAllowedPullback;

   if(!bearishRetracement ||
      !retracementSmallEnough ||
      !retracementShallowEnough)
   {
      return;
   }

   //===============================================================
   // 3. Bullish continuation
   //===============================================================

   bool bullishContinuation =
      continuation.close >
      continuation.open;

   bool closedBeyondRetracement =
      continuation.close >
      retracement.high;

   if(!bullishContinuation)
      return;

   if(InpRequireCloseBeyondRetracement &&
      !closedBeyondRetracement)
   {
      return;
   }

   //===============================================================
   // 4. Entry and stop
   //===============================================================

   double entryBuffer =
      continuationRange *
      InpEntryBufferPercent /
      100.0;

   double entryPrice =
      continuation.high +
      entryBuffer;

   // Stop is positioned at a 75% retracement of the impulse,
   // measured downward from the impulse high.
   double stopPrice =
      impulse.high -
      impulseRange *
      InpStopRetracementPercent /
      100.0;

   entryPrice =
      NormalizePrice(entryPrice);

   stopPrice =
      NormalizePrice(stopPrice);

   if(stopPrice >= entryPrice)
      return;

   double initialRisk =
      entryPrice -
      stopPrice;

   if(initialRisk <= 0.0)
      return;

   MqlTick tick;

   if(!SymbolInfoTick(
         InpSymbol,
         tick
      ))
   {
      return;
   }

   double point =
      SymbolInfoDouble(
         InpSymbol,
         SYMBOL_POINT
      );

   int stopsLevelPoints =
      (int)SymbolInfoInteger(
         InpSymbol,
         SYMBOL_TRADE_STOPS_LEVEL
      );

   double minimumDistance =
      stopsLevelPoints *
      point;

   if(entryPrice <=
      tick.ask +
      minimumDistance)
   {
      LogMessage(
         "Signal skipped because market price already reached the entry."
      );

      return;
   }

   if(initialRisk <
      minimumDistance)
   {
      LogMessage(
         "Signal skipped because the stop distance is below the broker minimum."
      );

      return;
   }

   double volume =
      CalculateRiskVolume(
         entryPrice,
         stopPrice
      );

   if(volume <= 0.0)
      return;

   int timeframeSeconds =
      PeriodSeconds(
         InpSignalTimeframe
      );

   if(timeframeSeconds <= 0)
      return;

   datetime expiration =
      TimeCurrent() +
      InpPendingExpiryBars *
      timeframeSeconds;

   Trade.SetExpertMagicNumber(
      InpMagicNumber
   );

   Trade.SetDeviationInPoints(
      InpDeviationPoints
   );

   Trade.SetTypeFillingBySymbol(
      InpSymbol
   );

   bool placed =
      Trade.BuyStop(
         volume,
         entryPrice,
         InpSymbol,
         stopPrice,
         0.0,
         ORDER_TIME_SPECIFIED,
         expiration,
         "Aurum Pulse M3 Demo"
      );

   if(!placed)
   {
      LogMessage(
         "Buy stop failed: " +
         Trade.ResultRetcodeDescription()
      );

      return;
   }

   g_InitialRisk =
      initialRisk;

   g_TrailDistance =
      retracementRange;

   g_InitialVolume =
      volume;

   g_HighestSinceEntry =
      0.0;

   SaveState();

   DrawLevel(
      "AURUM_PULSE_ENTRY",
      entryPrice,
      clrDodgerBlue
   );

   DrawLevel(
      "AURUM_PULSE_INITIAL_SL",
      stopPrice,
      clrTomato
   );

   LogMessage(
      "Buy stop placed | Entry=" +
      DoubleToString(entryPrice, 3) +
      " | Stop=" +
      DoubleToString(stopPrice, 3) +
      " | Risk=" +
      DoubleToString(
         InpRiskPercent,
         2
      ) +
      "% | Volume=" +
      DoubleToString(
         volume,
         GetVolumeDigits()
      ) +
      " | Trail distance=" +
      DoubleToString(
         g_TrailDistance,
         3
      )
   );
}

//====================================================================
// OPEN-POSITION MANAGEMENT
//====================================================================

void ManageOpenPosition()
{
   ulong positionTicket = 0;

   if(!SelectStrategyPosition(
         positionTicket
      ))
   {
      if(!HasStrategyPendingOrder())
         ClearState();

      return;
   }

   double entryPrice =
      PositionGetDouble(
         POSITION_PRICE_OPEN
      );

   double currentStop =
      PositionGetDouble(
         POSITION_SL
      );

   MqlTick tick;

   if(!SymbolInfoTick(
         InpSymbol,
         tick
      ))
   {
      return;
   }

   if(g_InitialRisk <= 0.0 ||
      g_TrailDistance <= 0.0)
   {
      LoadState();
   }

   // Emergency reconstruction if the terminal restarted and
   // the saved initial-risk value is unavailable.
   if(g_InitialRisk <= 0.0 &&
      currentStop > 0.0 &&
      currentStop < entryPrice)
   {
      g_InitialRisk =
         entryPrice -
         currentStop;
   }

   if(g_HighestSinceEntry <= 0.0)
   {
      g_HighestSinceEntry =
         MathMax(
            entryPrice,
            tick.bid
         );
   }

   if(tick.bid >
      g_HighestSinceEntry)
   {
      g_HighestSinceEntry =
         tick.bid;
   }

   if(!InpUseTrailingStop ||
      g_InitialRisk <= 0.0 ||
      g_TrailDistance <= 0.0)
   {
      return;
   }

   double favorableMovement =
      tick.bid -
      entryPrice;

   double activationDistance =
      g_InitialRisk *
      InpTrailActivationR;

   if(favorableMovement <
      activationDistance)
   {
      return;
   }

   double point =
      SymbolInfoDouble(
         InpSymbol,
         SYMBOL_POINT
      );

   double minimumTrailDistance =
      InpMinimumTrailPoints *
      point;

   double activeTrailDistance =
      MathMax(
         g_TrailDistance,
         minimumTrailDistance
      );

   double proposedStop =
      g_HighestSinceEntry -
      activeTrailDistance;

   proposedStop =
      NormalizePrice(
         proposedStop
      );

   int stopsLevelPoints =
      (int)SymbolInfoInteger(
         InpSymbol,
         SYMBOL_TRADE_STOPS_LEVEL
      );

   double brokerMinimumDistance =
      stopsLevelPoints *
      point;

   if(proposedStop >=
      tick.bid -
      brokerMinimumDistance)
   {
      return;
   }

   // The trailing stop may tighten but must never widen.
   if(currentStop > 0.0 &&
      proposedStop <= currentStop)
   {
      return;
   }

   bool modified =
      Trade.PositionModify(
         positionTicket,
         proposedStop,
         0.0
      );

   if(modified)
   {
      DrawLevel(
         "AURUM_PULSE_TRAILING_SL",
         proposedStop,
         clrLimeGreen
      );

      LogMessage(
         "Trailing stop moved to " +
         DoubleToString(
            proposedStop,
            3
         )
      );
   }
   else
   {
      LogMessage(
         "Trailing-stop modification failed: " +
         Trade.ResultRetcodeDescription()
      );
   }
}

//====================================================================
// INPUT VALIDATION
//====================================================================

bool InputsAreValid()
{
   if(InpATRPeriod < 2)
   {
      Print(
         "Aurum Pulse M3: ATR period must be at least 2."
      );

      return false;
   }

   if(InpImpulseMinimumATR <= 0.0)
   {
      Print(
         "Aurum Pulse M3: impulse ATR threshold must be positive."
      );

      return false;
   }

   if(InpImpulseMinimumBody <= 0.0 ||
      InpImpulseMinimumBody > 1.0)
   {
      Print(
         "Aurum Pulse M3: impulse body ratio must be between 0 and 1."
      );

      return false;
   }

   if(InpMaximumRetracementRange <= 0.0 ||
      InpMaximumRetracementRange > 1.0)
   {
      Print(
         "Aurum Pulse M3: retracement range ratio must be between 0 and 1."
      );

      return false;
   }

   if(InpMaximumRetracementDepth <= 0.0 ||
      InpMaximumRetracementDepth > 1.0)
   {
      Print(
         "Aurum Pulse M3: retracement depth must be between 0 and 1."
      );

      return false;
   }

   if(InpEntryBufferPercent < 0.0)
   {
      Print(
         "Aurum Pulse M3: entry buffer cannot be negative."
      );

      return false;
   }

   if(InpPendingExpiryBars < 1)
   {
      Print(
         "Aurum Pulse M3: pending expiry must be at least one bar."
      );

      return false;
   }

   if(InpStopRetracementPercent <= 0.0 ||
      InpStopRetracementPercent >= 100.0)
   {
      Print(
         "Aurum Pulse M3: stop retracement must be between 0 and 100."
      );

      return false;
   }

   if(InpRiskPercent <= 0.0)
   {
      Print(
         "Aurum Pulse M3: risk percentage must be positive."
      );

      return false;
   }

   if(InpTrailActivationR < 0.0)
   {
      Print(
         "Aurum Pulse M3: trailing activation cannot be negative."
      );

      return false;
   }

   if(InpMinimumTrailPoints < 0.0)
   {
      Print(
         "Aurum Pulse M3: minimum trail points cannot be negative."
      );

      return false;
   }

   return true;
}

//====================================================================
// INITIALIZATION
//====================================================================

int OnInit()
{
   if(!InputsAreValid())
      return INIT_PARAMETERS_INCORRECT;

   if(!SymbolSelect(
         InpSymbol,
         true
      ))
   {
      Print(
         "Aurum Pulse M3 could not select ",
         InpSymbol
      );

      return INIT_FAILED;
   }

   Trade.SetExpertMagicNumber(
      InpMagicNumber
   );

   Trade.SetDeviationInPoints(
      InpDeviationPoints
   );

   Trade.SetTypeFillingBySymbol(
      InpSymbol
   );

   LoadState();

   g_LastBarTime =
      iTime(
         InpSymbol,
         InpSignalTimeframe,
         0
      );

   Print(
      "Aurum Pulse M3 Demo initialized | ",
      InpSymbol,
      " | ",
      EnumToString(
         InpSignalTimeframe
      ),
      " | Minimum impulse ",
      DoubleToString(
         InpImpulseMinimumATR,
         2
      ),
      " ATR | Entry buffer ",
      DoubleToString(
         InpEntryBufferPercent,
         2
      ),
      "% | Risk ",
      DoubleToString(
         InpRiskPercent,
         2
      ),
      "%"
   );

   return INIT_SUCCEEDED;
}

//====================================================================
// TICK EVENT
//====================================================================

void OnTick()
{
   if(!InpEnableTrading)
      return;

   // Position management runs on every incoming tick.
   ManageOpenPosition();

   datetime currentBarTime =
      iTime(
         InpSymbol,
         InpSignalTimeframe,
         0
      );

   if(currentBarTime <= 0)
      return;

   if(currentBarTime ==
      g_LastBarTime)
   {
      return;
   }

   g_LastBarTime =
      currentBarTime;

   // February and March are disabled in this frozen version.
   if(!IsMonthAllowed(
         currentBarTime
      ))
   {
      CancelStrategyPendingOrders();
      return;
   }

   // Entry evaluation occurs once at the opening of each new M3 bar
   // and uses only completed candles.
   EvaluateLongPattern();
}

//====================================================================
// DEINITIALIZATION
//====================================================================

void OnDeinit(const int reason)
{
   Comment("");
}
//+------------------------------------------------------------------+