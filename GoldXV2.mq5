//+------------------------------------------------------------------+
//| GoldTrendRider V1                                                |
//| XAUUSD Breakout Scalper EA                                      |
//+------------------------------------------------------------------+
#property strict

#include <Trade/Trade.mqh>

CTrade trade;

//==================================================================
// INPUTS
//==================================================================

input double Lots              = 0.01;

input double EntryDistance     = 1.00;
input double InitialSLDistance = 1.00;
input double BreakevenTrigger  = 0.50;
input double TrailingDistance  = 0.50;

input ulong MagicNumber        = 260821;

input bool OneCyclePerBar      = false;
input ENUM_TIMEFRAMES CycleTF  = PERIOD_M1;


//==================================================================
// STATE
//==================================================================

enum EAState
{
   STATE_IDLE = 0,
   STATE_WAITING,
   STATE_BUY,
   STATE_SELL
};

EAState state = STATE_IDLE;

ulong buyStopTicket  = 0;
ulong sellStopTicket = 0;

bool trailingActive = false;

datetime lastCycleBar = 0;


//==================================================================
// INITIALIZATION
//==================================================================

int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);

   Print("==========================================");
   Print("GoldTrendRider V1 initialized");
   Print("Symbol: ", _Symbol);
   Print("Lots: ", DoubleToString(Lots, 2));
   Print("Entry Distance: $", DoubleToString(EntryDistance, 2));
   Print("Initial SL: $", DoubleToString(InitialSLDistance, 2));
   Print("BE Trigger: $", DoubleToString(BreakevenTrigger, 2));
   Print("Trailing: $", DoubleToString(TrailingDistance, 2));
   Print("Magic: ", MagicNumber);
   Print("==========================================");

   return(INIT_SUCCEEDED);
}


//==================================================================
// DEINITIALIZATION
//==================================================================

void OnDeinit(const int reason)
{
   Print("GoldTrendRider V1 stopped.");
}


//==================================================================
// MAIN TICK
//==================================================================

void OnTick()
{
   // ---------------------------------------------------------------
   // If position exists, manage it
   // ---------------------------------------------------------------

   if(HasOurPosition())
   {
      ManagePosition();
      return;
   }


   // ---------------------------------------------------------------
   // If pending orders exist, wait
   // ---------------------------------------------------------------

   if(HasOurPendingOrders())
   {
      state = STATE_WAITING;
      return;
   }


   // ---------------------------------------------------------------
   // No position + no pending orders
   // Start next cycle
   // ---------------------------------------------------------------

   StartNewCycle();
}


//==================================================================
// TRADE TRANSACTION
//
// Detect actual execution of pending BUY STOP / SELL STOP.
// Then reset SL using ACTUAL execution price.
//==================================================================

void OnTradeTransaction(
   const MqlTradeTransaction& trans,
   const MqlTradeRequest& request,
   const MqlTradeResult& result
)
{
   // Only interested in new deals
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD)
      return;

   if(trans.deal == 0)
      return;


   // ---------------------------------------------------------------
   // Select deal
   // ---------------------------------------------------------------

   if(!HistoryDealSelect(trans.deal))
      return;


   // ---------------------------------------------------------------
   // Check symbol
   // ---------------------------------------------------------------

   string symbol = HistoryDealGetString(
      trans.deal,
      DEAL_SYMBOL
   );

   if(symbol != _Symbol)
      return;


   // ---------------------------------------------------------------
   // Check magic
   // ---------------------------------------------------------------

   long magic = HistoryDealGetInteger(
      trans.deal,
      DEAL_MAGIC
   );

   if(magic != (long)MagicNumber)
      return;


   // ---------------------------------------------------------------
   // Check deal entry
   // ---------------------------------------------------------------

   long entryType = HistoryDealGetInteger(
      trans.deal,
      DEAL_ENTRY
   );

   if(entryType != DEAL_ENTRY_IN)
      return;


   // ---------------------------------------------------------------
   // Get deal type
   // ---------------------------------------------------------------

   long dealType = HistoryDealGetInteger(
      trans.deal,
      DEAL_TYPE
   );

   if(dealType != DEAL_TYPE_BUY &&
      dealType != DEAL_TYPE_SELL)
   {
      return;
   }


   // ---------------------------------------------------------------
   // ACTUAL BROKER EXECUTION PRICE
   // ---------------------------------------------------------------

   double actualEntry = HistoryDealGetDouble(
      trans.deal,
      DEAL_PRICE
   );

   if(actualEntry <= 0.0)
      return;


   Print("------------------------------------------");
   Print("NEW POSITION EXECUTED");

   if(dealType == DEAL_TYPE_BUY)
      Print("Direction: BUY");
   else
      Print("Direction: SELL");

   Print(
      "Actual execution: ",
      DoubleToString(actualEntry, PriceDigits())
   );


   // ---------------------------------------------------------------
   // Find our position
   // ---------------------------------------------------------------

   ulong positionTicket = GetOurPositionTicket();

   if(positionTicket == 0)
   {
      Print("WARNING: Position ticket not found.");
      return;
   }


   if(!PositionSelectByTicket(positionTicket))
   {
      Print("WARNING: Could not select position.");
      return;
   }


   // ---------------------------------------------------------------
   // Calculate EXACT initial SL from actual fill
   // ---------------------------------------------------------------

   double newSL = 0.0;

   if(dealType == DEAL_TYPE_BUY)
   {
      newSL = NormalizePrice(
         actualEntry - InitialSLDistance
      );
   }
   else
   {
      newSL = NormalizePrice(
         actualEntry + InitialSLDistance
      );
   }


   // ---------------------------------------------------------------
   // Check broker stop-distance restrictions
   // ---------------------------------------------------------------

   if(CheckPositionSLDistance(dealType, newSL))
   {
      if(ModifyPositionSL(positionTicket, newSL))
      {
         Print(
            "Initial SL corrected from actual execution."
         );

         Print(
            "Actual Entry: ",
            DoubleToString(actualEntry, PriceDigits())
         );

         Print(
            "New SL: ",
            DoubleToString(newSL, PriceDigits())
         );

         Print(
            "SL Distance: $",
            DoubleToString(
               MathAbs(actualEntry - newSL),
               2
            )
         );
      }
   }
   else
   {
      Print(
         "WARNING: Exact initial SL rejected by broker stop-distance rules."
      );

      Print(
         "Requested SL: ",
         DoubleToString(newSL, PriceDigits())
      );

      // The provisional SL remains in place.
   }


   // ---------------------------------------------------------------
   // Cancel opposite pending order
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

   Print("------------------------------------------");
}


//==================================================================
// START NEW CYCLE
//==================================================================

void StartNewCycle()
{
   // ---------------------------------------------------------------
   // Optional one-cycle-per-bar protection
   // ---------------------------------------------------------------

   if(OneCyclePerBar)
   {
      datetime currentBar = iTime(
         _Symbol,
         CycleTF,
         0
      );

      if(currentBar == 0)
         return;

      if(currentBar == lastCycleBar)
         return;

      lastCycleBar = currentBar;
   }


   // ---------------------------------------------------------------
   // Current market prices
   // ---------------------------------------------------------------

   double bid = SymbolInfoDouble(
      _Symbol,
      SYMBOL_BID
   );

   double ask = SymbolInfoDouble(
      _Symbol,
      SYMBOL_ASK
   );

   if(bid <= 0.0 || ask <= 0.0)
      return;


   // ---------------------------------------------------------------
   // IMPORTANT
   //
   // BUY STOP uses ASK.
   // SELL STOP uses BID.
   // ---------------------------------------------------------------

   double buyEntry = NormalizePrice(
      ask + EntryDistance
   );

   double sellEntry = NormalizePrice(
      bid - EntryDistance
   );


   // ---------------------------------------------------------------
   // Provisional SL
   //
   // This is based on requested pending-entry price.
   //
   // OnTradeTransaction() immediately recalculates SL using
   // the ACTUAL execution price.
   // ---------------------------------------------------------------

   double buySL = NormalizePrice(
      buyEntry - InitialSLDistance
   );

   double sellSL = NormalizePrice(
      sellEntry + InitialSLDistance
   );


   // ---------------------------------------------------------------
   // Log market conditions
   // ---------------------------------------------------------------

   Print("------------------------------------------");
   Print("NEW CYCLE");

   Print(
      "Bid: ",
      DoubleToString(bid, PriceDigits())
   );

   Print(
      "Ask: ",
      DoubleToString(ask, PriceDigits())
   );

   Print(
      "Spread: $",
      DoubleToString(ask - bid, 2)
   );

   Print(
      "BUY STOP: ",
      DoubleToString(buyEntry, PriceDigits())
   );

   Print(
      "SELL STOP: ",
      DoubleToString(sellEntry, PriceDigits())
   );


   // ---------------------------------------------------------------
   // Validate pending order distances
   // ---------------------------------------------------------------

   if(!CheckStopDistance(buyEntry))
   {
      Print("BUY STOP too close to market.");
      return;
   }

   if(!CheckStopDistance(sellEntry))
   {
      Print("SELL STOP too close to market.");
      return;
   }


   // ---------------------------------------------------------------
   // BUY STOP
   // ---------------------------------------------------------------

   bool buyPlaced = trade.BuyStop(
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
      buyStopTicket = trade.ResultOrder();

      Print("BUY STOP placed.");
      Print(
         "Ticket: ",
         buyStopTicket
      );

      Print(
         "Entry: ",
         DoubleToString(buyEntry, PriceDigits())
      );

      Print(
         "Provisional SL: ",
         DoubleToString(buySL, PriceDigits())
      );
   }
   else
   {
      Print("BUY STOP FAILED.");
      Print(
         "Retcode: ",
         trade.ResultRetcode()
      );

      Print(
         "Error: ",
         trade.ResultRetcodeDescription()
      );
   }


   // ---------------------------------------------------------------
   // SELL STOP
   // ---------------------------------------------------------------

   bool sellPlaced = trade.SellStop(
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
      sellStopTicket = trade.ResultOrder();

      Print("SELL STOP placed.");

      Print(
         "Ticket: ",
         sellStopTicket
      );

      Print(
         "Entry: ",
         DoubleToString(sellEntry, PriceDigits())
      );

      Print(
         "Provisional SL: ",
         DoubleToString(sellSL, PriceDigits())
      );
   }
   else
   {
      Print("SELL STOP FAILED.");

      Print(
         "Retcode: ",
         trade.ResultRetcode()
      );

      Print(
         "Error: ",
         trade.ResultRetcodeDescription()
      );
   }


   state = STATE_WAITING;

   trailingActive = false;

   Print("------------------------------------------");
}


//==================================================================
// MANAGE POSITION
//==================================================================

void ManagePosition()
{
   ulong ticket = GetOurPositionTicket();

   if(ticket == 0)
      return;

   if(!PositionSelectByTicket(ticket))
      return;


   long positionType = PositionGetInteger(
      POSITION_TYPE
   );

   double entryPrice = PositionGetDouble(
      POSITION_PRICE_OPEN
   );

   double currentSL = PositionGetDouble(
      POSITION_SL
   );

   double bid = SymbolInfoDouble(
      _Symbol,
      SYMBOL_BID
   );

   double ask = SymbolInfoDouble(
      _Symbol,
      SYMBOL_ASK
   );


   //================================================================
   // BUY
   //================================================================

   if(positionType == POSITION_TYPE_BUY)
   {
      state = STATE_BUY;

      // BUY profit is based on BID
      double profitDistance = bid - entryPrice;


      // -------------------------------------------------------------
      // Activate BE / trailing at +$0.50
      // -------------------------------------------------------------

      if(profitDistance >= BreakevenTrigger)
      {
         trailingActive = true;


         // ----------------------------------------------------------
         // First move to BE
         // ----------------------------------------------------------

         if(currentSL == 0.0 ||
            currentSL < entryPrice)
         {
            double breakEvenSL = NormalizePrice(
               entryPrice
            );

            if(ModifyPositionSL(
                  ticket,
                  breakEvenSL
               ))
            {
               currentSL = breakEvenSL;

               Print(
                  "BUY SL moved to BE: ",
                  DoubleToString(
                     breakEvenSL,
                     PriceDigits()
                  )
               );
            }
         }


         // ----------------------------------------------------------
         // Dynamic BUY trailing
         //
         // SL = current BID - $0.50
         // ----------------------------------------------------------

         double newSL = NormalizePrice(
            bid - TrailingDistance
         );


         // Never move SL backwards
         if(newSL > currentSL &&
            newSL > entryPrice)
         {
            if(ModifyPositionSL(
                  ticket,
                  newSL
               ))
            {
               Print(
                  "BUY trailing SL: ",
                  DoubleToString(
                     newSL,
                     PriceDigits()
                  )
               );
            }
         }
      }
   }


   //================================================================
   // SELL
   //================================================================

   else if(positionType == POSITION_TYPE_SELL)
   {
      state = STATE_SELL;

      // SELL profit is based on ASK
      double profitDistance = entryPrice - ask;


      // -------------------------------------------------------------
      // Activate BE / trailing at +$0.50
      // -------------------------------------------------------------

      if(profitDistance >= BreakevenTrigger)
      {
         trailingActive = true;


         // ----------------------------------------------------------
         // First move to BE
         // ----------------------------------------------------------

         if(currentSL == 0.0 ||
            currentSL > entryPrice)
         {
            double breakEvenSL = NormalizePrice(
               entryPrice
            );

            if(ModifyPositionSL(
                  ticket,
                  breakEvenSL
               ))
            {
               currentSL = breakEvenSL;

               Print(
                  "SELL SL moved to BE: ",
                  DoubleToString(
                     breakEvenSL,
                     PriceDigits()
                  )
               );
            }
         }


         // ----------------------------------------------------------
         // Dynamic SELL trailing
         //
         // SL = current ASK + $0.50
         // ----------------------------------------------------------

         double newSL = NormalizePrice(
            ask + TrailingDistance
         );


         // Never move SL backwards
         if(
            (currentSL == 0.0 ||
             newSL < currentSL) &&
            newSL < entryPrice
         )
         {
            if(ModifyPositionSL(
                  ticket,
                  newSL
               ))
            {
               Print(
                  "SELL trailing SL: ",
                  DoubleToString(
                     newSL,
                     PriceDigits()
                  )
               );
            }
         }
      }
   }
}


//==================================================================
// MODIFY POSITION SL
//==================================================================

bool ModifyPositionSL(
   ulong ticket,
   double newSL
)
{
   if(!PositionSelectByTicket(ticket))
      return false;


   double currentTP = PositionGetDouble(
      POSITION_TP
   );


   bool result = trade.PositionModify(
      ticket,
      newSL,
      currentTP
   );


   if(!result)
   {
      Print(
         "SL modification FAILED."
      );

      Print(
         "Ticket: ",
         ticket
      );

      Print(
         "Requested SL: ",
         DoubleToString(
            newSL,
            PriceDigits()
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


//==================================================================
// CHECK POSITION SL DISTANCE
//==================================================================

bool CheckPositionSLDistance(
   long dealType,
   double sl
)
{
   long stopsLevel = SymbolInfoInteger(
      _Symbol,
      SYMBOL_TRADE_STOPS_LEVEL
   );

   long freezeLevel = SymbolInfoInteger(
      _Symbol,
      SYMBOL_TRADE_FREEZE_LEVEL
   );


   double point = SymbolInfoDouble(
      _Symbol,
      SYMBOL_POINT
   );


   double minDistance = MathMax(
      stopsLevel,
      freezeLevel
   ) * point;


   double bid = SymbolInfoDouble(
      _Symbol,
      SYMBOL_BID
   );

   double ask = SymbolInfoDouble(
      _Symbol,
      SYMBOL_ASK
   );


   double distance = 0.0;


   // BUY SL must be below BID
   if(dealType == DEAL_TYPE_BUY)
   {
      distance = bid - sl;
   }


   // SELL SL must be above ASK
   else if(dealType == DEAL_TYPE_SELL)
   {
      distance = sl - ask;
   }
   else
   {
      return false;
   }


   return(distance >= minDistance);
}


//==================================================================
// CANCEL OPPOSITE PENDING ORDERS
//==================================================================

void CancelOppositeOrders()
{
   for(
      int i = OrdersTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket = OrderGetTicket(i);

      if(ticket == 0)
         continue;


      if(!OrderSelect(ticket))
         continue;


      string symbol = OrderGetString(
         ORDER_SYMBOL
      );

      if(symbol != _Symbol)
         continue;


      long magic = OrderGetInteger(
         ORDER_MAGIC
      );

      if(magic != (long)MagicNumber)
         continue;


      ENUM_ORDER_TYPE type =
         (ENUM_ORDER_TYPE)
         OrderGetInteger(
            ORDER_TYPE
         );


      if(type == ORDER_TYPE_BUY_STOP ||
         type == ORDER_TYPE_SELL_STOP)
      {
         if(trade.OrderDelete(ticket))
         {
            Print(
               "Pending order cancelled: ",
               ticket
            );
         }
         else
         {
            Print(
               "Failed to cancel pending order: ",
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
      }
   }


   buyStopTicket = 0;
   sellStopTicket = 0;
}


//==================================================================
// CHECK OUR POSITION
//==================================================================

bool HasOurPosition()
{
   for(
      int i = PositionsTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;


      if(!PositionSelectByTicket(ticket))
         continue;


      string symbol = PositionGetString(
         POSITION_SYMBOL
      );

      if(symbol != _Symbol)
         continue;


      long magic = PositionGetInteger(
         POSITION_MAGIC
      );

      if(magic != (long)MagicNumber)
         continue;


      return true;
   }


   return false;
}


//==================================================================
// GET OUR POSITION TICKET
//==================================================================

ulong GetOurPositionTicket()
{
   for(
      int i = PositionsTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;


      if(!PositionSelectByTicket(ticket))
         continue;


      string symbol = PositionGetString(
         POSITION_SYMBOL
      );

      if(symbol != _Symbol)
         continue;


      long magic = PositionGetInteger(
         POSITION_MAGIC
      );

      if(magic != (long)MagicNumber)
         continue;


      return ticket;
   }


   return 0;
}


//==================================================================
// CHECK OUR PENDING ORDERS
//==================================================================

bool HasOurPendingOrders()
{
   for(
      int i = OrdersTotal() - 1;
      i >= 0;
      i--
   )
   {
      ulong ticket = OrderGetTicket(i);

      if(ticket == 0)
         continue;


      if(!OrderSelect(ticket))
         continue;


      string symbol = OrderGetString(
         ORDER_SYMBOL
      );

      if(symbol != _Symbol)
         continue;


      long magic = OrderGetInteger(
         ORDER_MAGIC
      );

      if(magic != (long)MagicNumber)
         continue;


      ENUM_ORDER_TYPE type =
         (ENUM_ORDER_TYPE)
         OrderGetInteger(
            ORDER_TYPE
         );


      if(type == ORDER_TYPE_BUY_STOP ||
         type == ORDER_TYPE_SELL_STOP)
      {
         return true;
      }
   }


   return false;
}


//==================================================================
// CHECK MINIMUM PENDING ORDER DISTANCE
//==================================================================

bool CheckStopDistance(double price)
{
   long stopsLevel = SymbolInfoInteger(
      _Symbol,
      SYMBOL_TRADE_STOPS_LEVEL
   );


   long freezeLevel = SymbolInfoInteger(
      _Symbol,
      SYMBOL_TRADE_FREEZE_LEVEL
   );


   double point = SymbolInfoDouble(
      _Symbol,
      SYMBOL_POINT
   );


   double minDistance = MathMax(
      stopsLevel,
      freezeLevel
   ) * point;


   double bid = SymbolInfoDouble(
      _Symbol,
      SYMBOL_BID
   );


   double ask = SymbolInfoDouble(
      _Symbol,
      SYMBOL_ASK
   );


   double distance = 0.0;


   // BUY STOP is above ASK
   if(price > ask)
   {
      distance = price - ask;
   }
   else
   {
      // SELL STOP is below BID
      distance = bid - price;
   }


   return(distance >= minDistance);
}


//==================================================================
// PRICE DIGITS
//==================================================================

int PriceDigits()
{
   return(
      (int)SymbolInfoInteger(
         _Symbol,
         SYMBOL_DIGITS
      )
   );
}


//==================================================================
// NORMALIZE PRICE
//==================================================================

double NormalizePrice(double price)
{
   return NormalizeDouble(
      price,
      PriceDigits()
   );
}


//+------------------------------------------------------------------+
//| END                                                              |
//+------------------------------------------------------------------+