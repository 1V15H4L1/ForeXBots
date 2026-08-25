//+------------------------------------------------------------------+
//| GoldTrendRider V2                                                |
//| XAUUSD $1 Breakout Scalper EA                                    |
//| MT5 Expert Advisor                                               |
//+------------------------------------------------------------------+
#property strict

#include <Trade/Trade.mqh>

CTrade trade;

//-------------------------------------------------------------------
// INPUTS
//-------------------------------------------------------------------
input double Lots                  = 0.01;

input double EntryDistance         = 1.00;   // Pending order distance
input double InitialSLDistance     = 1.00;   // Initial SL distance
input double BreakevenTrigger      = 0.50;   // Profit required for BE
input double TrailingDistance      = 0.50;   // Trailing distance

input ulong  MagicNumber            = 260821;

input bool   OneCyclePerBar         = false;
input ENUM_TIMEFRAMES CycleTF       = PERIOD_M1;

//-------------------------------------------------------------------
// STATE
//-------------------------------------------------------------------
enum EAState
{
   STATE_IDLE,
   STATE_WAITING,
   STATE_BUY,
   STATE_SELL
};

EAState state = STATE_IDLE;

double cyclePrice = 0.0;

ulong buyStopTicket  = 0;
ulong sellStopTicket = 0;

bool trailingActive = false;

//-------------------------------------------------------------------
// INITIALIZATION
//-------------------------------------------------------------------
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);

   Print("GoldTrendRider V1 initialized.");

   return(INIT_SUCCEEDED);
}

//-------------------------------------------------------------------
// DEINITIALIZATION
//-------------------------------------------------------------------
void OnDeinit(const int reason)
{
   Print("GoldTrendRider V1 stopped.");
}

//-------------------------------------------------------------------
// MAIN TICK
//-------------------------------------------------------------------
void OnTick()
{
   // ---------------------------------------------------------------
   // Check if we currently have an active position
   // ---------------------------------------------------------------
   if(HasOurPosition())
   {
      ManagePosition();
      return;
   }

   // ---------------------------------------------------------------
   // If no position, check pending orders
   // ---------------------------------------------------------------
   if(HasOurPendingOrders())
   {
      state = STATE_WAITING;
      return;
   }

   // ---------------------------------------------------------------
   // No position + no pending orders = start new cycle
   // ---------------------------------------------------------------
   StartNewCycle();
}

//-------------------------------------------------------------------
// TRADE TRANSACTION
//
// Used to detect the ACTUAL execution price of a pending order.
// This allows the EA to set the initial SL exactly $1 away from
// the actual broker fill price.
//-------------------------------------------------------------------
void OnTradeTransaction(
   const MqlTradeTransaction& trans,
   const MqlTradeRequest& request,
   const MqlTradeResult& result
)
{
   // We only care about newly added deals
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD)
      return;

   if(trans.deal == 0)
      return;

   // Select the deal from history
   if(!HistoryDealSelect(trans.deal))
      return;

   string symbol =
      HistoryDealGetString(
         trans.deal,
         DEAL_SYMBOL
      );

   long magic =
      HistoryDealGetInteger(
         trans.deal,
         DEAL_MAGIC
      );

   // Only our symbol
   if(symbol != _Symbol)
      return;

   // Only our EA
   if(magic != (long)MagicNumber)
      return;

   // ---------------------------------------------------------------
   // Check that this deal is an ENTRY
   // ---------------------------------------------------------------
   long entryType =
      HistoryDealGetInteger(
         trans.deal,
         DEAL_ENTRY
      );

   if(entryType != DEAL_ENTRY_IN)
      return;

   // ---------------------------------------------------------------
   // Get actual execution type
   // ---------------------------------------------------------------
   long dealType =
      HistoryDealGetInteger(
         trans.deal,
         DEAL_TYPE
      );

   // Only BUY / SELL
   if(dealType != DEAL_TYPE_BUY &&
      dealType != DEAL_TYPE_SELL)
   {
      return;
   }

   // ---------------------------------------------------------------
   // ACTUAL BROKER EXECUTION PRICE
   // ---------------------------------------------------------------
   double actualEntry =
      HistoryDealGetDouble(
         trans.deal,
         DEAL_PRICE
      );

   if(actualEntry <= 0.0)
      return;

   Print(
      "================================================="
   );

   Print(
      "NEW POSITION EXECUTED"
   );

   Print(
      "Type: ",
      dealType == DEAL_TYPE_BUY ? "BUY" : "SELL"
   );

   Print(
      "Actual Entry Price: ",
      DoubleToString(
         actualEntry,
         (int)SymbolInfoInteger(
            _Symbol,
            SYMBOL_DIGITS
         )
      )
   );

   // ---------------------------------------------------------------
   // Find our active position
   // ---------------------------------------------------------------
   ulong positionTicket = GetOurPositionTicket();

   if(positionTicket == 0)
   {
      Print(
         "WARNING: Position ticket not found after execution."
      );

      return;
   }

   if(!PositionSelectByTicket(positionTicket))
      return;

   // ---------------------------------------------------------------
   // Calculate EXACT $1 initial SL from ACTUAL fill
   // ---------------------------------------------------------------
   double newSL = 0.0;

   if(dealType == DEAL_TYPE_BUY)
   {
      newSL =
         NormalizePrice(
            actualEntry - InitialSLDistance
         );
   }
   else
   if(dealType == DEAL_TYPE_SELL)
   {
      newSL =
         NormalizePrice(
            actualEntry + InitialSLDistance
         );
   }

   // ---------------------------------------------------------------
   // Check broker stop-distance rules before modification
   // ---------------------------------------------------------------
   if(!CheckPositionSLDistance(
         dealType,
         newSL
      ))
   {
      Print(
         "WARNING: Exact $",
         DoubleToString(
            InitialSLDistance,
            2
         ),
         " SL violates broker minimum stop distance."
      );

      // We do NOT silently move the SL farther away.
      // The provisional pending-order SL remains in place.
   }
   else
   {
      if(ModifyPositionSL(
            positionTicket,
            newSL
         ))
      {
         double actualRiskDistance = 0.0;

         double positionEntry =
            PositionGetDouble(
               POSITION_PRICE_OPEN
            );

         if(dealType == DEAL_TYPE_BUY)
         {
            actualRiskDistance =
               positionEntry - newSL;
         }
         else
         {
            actualRiskDistance =
               newSL - positionEntry;
         }

         Print(
            "INITIAL SL UPDATED"
         );

         Print(
            "Position Entry: ",
            DoubleToString(
               positionEntry,
               (int)SymbolInfoInteger(
                  _Symbol,
                  SYMBOL_DIGITS
               )
            )
         );

         Print(
            "New SL: ",
            DoubleToString(
               newSL,
               (int)SymbolInfoInteger(
                  _Symbol,
                  SYMBOL_DIGITS
               )
            )
         );

         Print(
            "Actual SL Distance: $",
            DoubleToString(
               actualRiskDistance,
               2
            )
         );
      }
   }

   // ---------------------------------------------------------------
   // Cancel opposite pending orders
   // ---------------------------------------------------------------
   CancelOppositeOrders();

   // ---------------------------------------------------------------
   // Update state
   // ---------------------------------------------------------------
   if(dealType == DEAL_TYPE_BUY)
      state = STATE_BUY;
   else
      state = STATE_SELL;

   trailingActive = false;

   Print(
      "================================================="
   );
}

//-------------------------------------------------------------------
// START NEW CYCLE
//-------------------------------------------------------------------
void StartNewCycle()
{
   double bid =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_BID
      );

   double ask =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_ASK
      );

   if(bid <= 0.0 ||
      ask <= 0.0)
   {
      return;
   }

   // ---------------------------------------------------------------
   // IMPORTANT:
   //
   // BUY STOP is triggered by ASK.
   // SELL STOP is triggered by BID.
   //
   // Therefore we calculate each pending order from its respective
   // executable side rather than using the mid-price.
   // ---------------------------------------------------------------

   cyclePrice =
      (bid + ask) / 2.0;

   double buyEntry =
      NormalizePrice(
         ask + EntryDistance
      );

   double sellEntry =
      NormalizePrice(
         bid - EntryDistance
      );

   // ---------------------------------------------------------------
   // Provisional SL
   //
   // This is based on the requested pending price and provides
   // protection immediately if the pending order triggers.
   //
   // OnTradeTransaction() will immediately recalculate it using
   // the ACTUAL broker execution price.
   // ---------------------------------------------------------------

   double buySL =
      NormalizePrice(
         buyEntry - InitialSLDistance
      );

   double sellSL =
      NormalizePrice(
         sellEntry + InitialSLDistance
      );

   // ---------------------------------------------------------------
   // Print cycle information
   // ---------------------------------------------------------------
   Print(
      "-------------------------------------------------"
   );

   Print(
      "NEW CYCLE"
   );

   Print(
      "Bid: ",
      DoubleToString(
         bid,
         (int)SymbolInfoInteger(
            _Symbol,
            SYMBOL_DIGITS
         )
      )
   );

   Print(
      "Ask: ",
      DoubleToString(
         ask,
         (int)SymbolInfoInteger(
            _Symbol,
            SYMBOL_DIGITS
         )
      )
   );

   Print(
      "Spread: $",
      DoubleToString(
         ask - bid,
         2
      )
   );

   Print(
      "BUY STOP = ASK + $",
      DoubleToString(
         EntryDistance,
         2
      ),
      " = ",
      DoubleToString(
         buyEntry,
         (int)SymbolInfoInteger(
            _Symbol,
            SYMBOL_DIGITS
         )
      )
   );

   Print(
      "SELL STOP = BID - $",
      DoubleToString(
         EntryDistance,
         2
      ),
      " = ",
      DoubleToString(
         sellEntry,
         (int)SymbolInfoInteger(
            _Symbol,
            SYMBOL_DIGITS
         )
      );

   // ---------------------------------------------------------------
   // Check broker minimum stop distance
   // ---------------------------------------------------------------
   if(!CheckStopDistance(buyEntry))
   {
      Print(
         "Buy Stop too close to market."
      );

      return;
   }

   if(!CheckStopDistance(sellEntry))
   {
      Print(
         "Sell Stop too close to market."
      );

      return;
   }

   // ---------------------------------------------------------------
   // Place BUY STOP
   // ---------------------------------------------------------------
   bool buyPlaced =
      trade.BuyStop(
         Lots,
         buyEntry,
         _Symbol,
         buySL,
         0.0,
         ORDER_TIME_GTC,
         0,
         "GoldTrendRider BUY"
      );

   if(buyPlaced)
   {
      buyStopTicket =
         trade.ResultOrder();

      Print(
         "BUY STOP placed"
      );

      Print(
         "Entry: ",
         DoubleToString(
            buyEntry,
            (int)SymbolInfoInteger(
               _Symbol,
               SYMBOL_DIGITS
            )
         )
      );

      Print(
         "Provisional SL: ",
         DoubleToString(
            buySL,
            (int)SymbolInfoInteger(
               _Symbol,
               SYMBOL_DIGITS
            )
         )
      );

      Print(
         "Ticket: ",
         buyStopTicket
      );
   }
   else
   {
      Print(
         "BUY STOP failed."
      );

      Print(
         "Retcode: ",
         trade.ResultRetcode()
      );

      Print(
         "Description: ",
         trade.ResultRetcodeDescription()
      );
   }

   // ---------------------------------------------------------------
   // Place SELL STOP
   // ---------------------------------------------------------------
   bool sellPlaced =
      trade.SellStop(
         Lots,
         sellEntry,
         _Symbol,
         sellSL,
         0.0,
         ORDER_TIME_GTC,
         0,
         "GoldTrendRider SELL"
      );

   if(sellPlaced)
   {
      sellStopTicket =
         trade.ResultOrder();

      Print(
         "SELL STOP placed"
      );

      Print(
         "Entry: ",
         DoubleToString(
            sellEntry,
            (int)SymbolInfoInteger(
               _Symbol,
               SYMBOL_DIGITS
            )
         )
      );

      Print(
         "Provisional SL: ",
         DoubleToString(
            sellSL,
            (int)SymbolInfoInteger(
               _Symbol,
               SYMBOL_DIGITS
            )
         )
      );

      Print(
         "Ticket: ",
         sellStopTicket
      );
   }
   else
   {
      Print(
         "SELL STOP failed."
      );

      Print(
         "Retcode: ",
         trade.ResultRetcode()
      );

      Print(
         "Description: ",
         trade.ResultRetcodeDescription()
      );
   }

   state =
      STATE_WAITING;

   trailingActive = false;

   Print(
      "-------------------------------------------------"
   );
}

//-------------------------------------------------------------------
// MANAGE ACTIVE POSITION
//-------------------------------------------------------------------
void ManagePosition()
{
   ulong ticket =
      GetOurPositionTicket();

   if(ticket == 0)
      return;

   if(!PositionSelectByTicket(ticket))
      return;

   long positionType =
      PositionGetInteger(
         POSITION_TYPE
      );

   double entryPrice =
      PositionGetDouble(
         POSITION_PRICE_OPEN
      );

   double currentSL =
      PositionGetDouble(
         POSITION_SL
      );

   double bid =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_BID
      );

   double ask =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_ASK
      );

   // ===============================================================
   // BUY POSITION
   // ===============================================================
   if(positionType == POSITION_TYPE_BUY)
   {
      state = STATE_BUY;

      // BUY profit is measured from BID
      double profitDistance =
         bid - entryPrice;

      // ------------------------------------------------------------
      // Activate trailing after +$0.50
      // ------------------------------------------------------------
      if(profitDistance >= BreakevenTrigger)
      {
         trailingActive = true;

         double newSL;

         // ---------------------------------------------------------
         // First move to BE
         // ---------------------------------------------------------
         if(currentSL < entryPrice ||
            currentSL == 0.0)
         {
            newSL =
               NormalizePrice(
                  entryPrice
               );

            ModifyPositionSL(
               ticket,
               newSL
            );

            // Refresh current SL after modification
            if(PositionSelectByTicket(ticket))
            {
               currentSL =
                  PositionGetDouble(
                     POSITION_SL
                  );
            }
         }

         // ---------------------------------------------------------
         // Dynamic trailing
         //
         // BUY SL = current BID - $0.50
         // ---------------------------------------------------------
         newSL =
            NormalizePrice(
               bid - TrailingDistance
            );

         // Never move SL backwards
         if(newSL > currentSL &&
            newSL > entryPrice)
         {
            ModifyPositionSL(
               ticket,
               newSL
            );
         }
      }
   }

   // ===============================================================
   // SELL POSITION
   // ===============================================================
   else
   if(positionType == POSITION_TYPE_SELL)
   {
      state = STATE_SELL;

      // SELL profit is measured from ASK
      double profitDistance =
         entryPrice - ask;

      // ------------------------------------------------------------
      // Activate trailing after +$0.50
      // ------------------------------------------------------------
      if(profitDistance >= BreakevenTrigger)
      {
         trailingActive = true;

         double newSL;

         // ---------------------------------------------------------
         // First move to BE
         // ---------------------------------------------------------
         if(currentSL > entryPrice ||
            currentSL == 0.0)
         {
            newSL =
               NormalizePrice(
                  entryPrice
               );

            ModifyPositionSL(
               ticket,
               newSL
            );

            // Refresh current SL
            if(PositionSelectByTicket(ticket))
            {
               currentSL =
                  PositionGetDouble(
                     POSITION_SL
                  );
            }
         }

         // ---------------------------------------------------------
         // Dynamic trailing
         //
         // SELL SL = current ASK + $0.50
         // ---------------------------------------------------------
         newSL =
            NormalizePrice(
               ask + TrailingDistance
            );

         // Never move SL backwards
         if(
            (currentSL == 0.0 ||
             newSL < currentSL) &&
            newSL < entryPrice
         )
         {
            ModifyPositionSL(
               ticket,
               newSL
            );
         }
      }
   }
}

//-------------------------------------------------------------------
// MODIFY POSITION SL
//-------------------------------------------------------------------
bool ModifyPositionSL(
   ulong ticket,
   double newSL
)
{
   if(!PositionSelectByTicket(ticket))
      return false;

   double currentTP =
      PositionGetDouble(
         POSITION_TP
      );

   if(
      !trade.PositionModify(
         ticket,
         newSL,
         currentTP
      )
   )
   {
      Print(
         "Failed to modify SL."
      );

      Print(
         "Ticket: ",
         ticket
      );

      Print(
         "Requested SL: ",
         DoubleToString(
            newSL,
            (int)SymbolInfoInteger(
               _Symbol,
               SYMBOL_DIGITS
            )
         )
      );

      Print(
         "Retcode: ",
         trade.ResultRetcode()
      );

      Print(
         "Description: ",
         trade.ResultRetcodeDescription()
      );

      return false;
   }

   return true;
}

//-------------------------------------------------------------------
// CHECK POSITION SL DISTANCE
//-------------------------------------------------------------------
bool CheckPositionSLDistance(
   long dealType,
   double sl
)
{
   long stopsLevel =
      SymbolInfoInteger(
         _Symbol,
         SYMBOL_TRADE_STOPS_LEVEL
      );

   long freezeLevel =
      SymbolInfoInteger(
         _Symbol,
         SYMBOL_TRADE_FREEZE_LEVEL
      );

   double point =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_POINT
      );

   double minDistance =
      MathMax(
         stopsLevel,
         freezeLevel
      ) * point;

   double bid =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_BID
      );

   double ask =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_ASK
      );

   double distance = 0.0;

   // BUY SL is below BID
   if(dealType == DEAL_TYPE_BUY)
   {
      distance =
         bid - sl;
   }

   // SELL SL is above ASK
   else
   if(dealType == DEAL_TYPE_SELL)
   {
      distance =
         sl - ask;
   }
   else
   {
      return false;
   }

   return(distance >= minDistance);
}

//-------------------------------------------------------------------
// CANCEL OPPOSITE PENDING ORDER
//-------------------------------------------------------------------
void CancelOppositeOrders()
{
   for(
      int i = OrdersTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket =
         OrderGetTicket(i);

      if(ticket == 0)
         continue;

      if(!OrderSelect(ticket))
         continue;

      string symbol =
         OrderGetString(
            ORDER_SYMBOL
         );

      long magic =
         OrderGetInteger(
            ORDER_MAGIC
         );

      ENUM_ORDER_TYPE type =
         (ENUM_ORDER_TYPE)
         OrderGetInteger(
            ORDER_TYPE
         );

      if(symbol != _Symbol)
         continue;

      if(magic != (long)MagicNumber)
         continue;

      if(
         type == ORDER_TYPE_BUY_STOP ||
         type == ORDER_TYPE_SELL_STOP
      )
      {
         if(!trade.OrderDelete(ticket))
         {
            Print(
               "Failed to delete pending order: ",
               ticket
            );

            Print(
               "Retcode: ",
               trade.ResultRetcode()
            );

            Print(
               "Description: ",
               trade.ResultRetcodeDescription()
            );
         }
         else
         {
            Print(
               "Pending order cancelled: ",
               ticket
            );
         }
      }
   }

   // Clear stored tickets
   buyStopTicket = 0;
   sellStopTicket = 0;
}

//-------------------------------------------------------------------
// CHECK POSITIONS
//-------------------------------------------------------------------
bool HasOurPosition()
{
   for(
      int i = PositionsTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket =
         PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      string symbol =
         PositionGetString(
            POSITION_SYMBOL
         );

      long magic =
         PositionGetInteger(
            POSITION_MAGIC
         );

      if(
         symbol == _Symbol &&
         magic == (long)MagicNumber
      )
      {
         // Make sure opposite pending orders are removed
         CancelOppositeOrders();

         return true;
      }
   }

   return false;
}

//-------------------------------------------------------------------
// GET POSITION TICKET
//-------------------------------------------------------------------
ulong GetOurPositionTicket()
{
   for(
      int i = PositionsTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket =
         PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      string symbol =
         PositionGetString(
            POSITION_SYMBOL
         );

      long magic =
         PositionGetInteger(
            POSITION_MAGIC
         );

      if(
         symbol == _Symbol &&
         magic == (long)MagicNumber
      )
      {
         return ticket;
      }
   }

   return 0;
}

//-------------------------------------------------------------------
// CHECK PENDING ORDERS
//-------------------------------------------------------------------
bool HasOurPendingOrders()
{
   for(
      int i = OrdersTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket =
         OrderGetTicket(i);

      if(ticket == 0)
         continue;

      if(!OrderSelect(ticket))
         continue;

      string symbol =
         OrderGetString(
            ORDER_SYMBOL
         );

      long magic =
         OrderGetInteger(
            ORDER_MAGIC
         );

      ENUM_ORDER_TYPE type =
         (ENUM_ORDER_TYPE)
         OrderGetInteger(
            ORDER_TYPE
         );

      if(symbol != _Symbol)
         continue;

      if(magic != (long)MagicNumber)
         continue;

      if(
         type == ORDER_TYPE_BUY_STOP ||
         type == ORDER_TYPE_SELL_STOP
      )
      {
         return true;
      }
   }

   return false;
}

//-------------------------------------------------------------------
// CHECK MINIMUM PENDING ORDER DISTANCE
//-------------------------------------------------------------------
bool CheckStopDistance(double price)
{
   long stopsLevel =
      SymbolInfoInteger(
         _Symbol,
         SYMBOL_TRADE_STOPS_LEVEL
      );

   long freezeLevel =
      SymbolInfoInteger(
         _Symbol,
         SYMBOL_TRADE_FREEZE_LEVEL
      );

   double point =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_POINT
      );

   double minDistance =
      MathMax(
         stopsLevel,
         freezeLevel
      ) * point;

   double bid =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_BID
      );

   double ask =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_ASK
      );

   double distance;

   // BUY STOP is above ASK
   if(price > ask)
   {
      distance =
         price - ask;
   }
   else
   {
      // SELL STOP is below BID
      distance =
         bid - price;
   }

   return(distance >= minDistance);
}

//-------------------------------------------------------------------
// NORMALIZE PRICE
//-------------------------------------------------------------------
double NormalizePrice(double price)
{
   int digits =
      (int)SymbolInfoInteger(
         _Symbol,
         SYMBOL_DIGITS
      );

   return NormalizeDouble(
      price,
      digits
   );
}

//+------------------------------------------------------------------+
//| END OF GOLDTREND RIDER V1                                        |
//+------------------------------------------------------------------+