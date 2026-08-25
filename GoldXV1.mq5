//+------------------------------------------------------------------+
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

   Print("XAUUSD Breakout EA initialized.");

   return(INIT_SUCCEEDED);
}

//-------------------------------------------------------------------
// DEINITIALIZATION
//-------------------------------------------------------------------
void OnDeinit(const int reason)
{
   Print("EA stopped.");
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
// START NEW CYCLE
//-------------------------------------------------------------------
void StartNewCycle()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   if(bid <= 0 || ask <= 0)
      return;

   // Use current mid price as CMP
   cyclePrice = (bid + ask) / 2.0;

   double buyEntry  = NormalizePrice(cyclePrice + EntryDistance);
   double sellEntry = NormalizePrice(cyclePrice - EntryDistance);

   double buySL  = NormalizePrice(buyEntry - InitialSLDistance);
   double sellSL = NormalizePrice(sellEntry + InitialSLDistance);

   // ---------------------------------------------------------------
   // Check broker minimum stop distance
   // ---------------------------------------------------------------
   if(!CheckStopDistance(buyEntry))
   {
      Print("Buy Stop too close to market.");
      return;
   }

   if(!CheckStopDistance(sellEntry))
   {
      Print("Sell Stop too close to market.");
      return;
   }

   // ---------------------------------------------------------------
   // Place BUY STOP
   // ---------------------------------------------------------------
   bool buyPlaced = trade.BuyStop(
      Lots,
      buyEntry,
      _Symbol,
      buySL,
      0.0,
      ORDER_TIME_GTC,
      0,
      "XAU Breakout BUY"
   );

   if(buyPlaced)
   {
      buyStopTicket = trade.ResultOrder();

      Print(
         "BUY STOP placed | Entry: ",
         buyEntry,
         " | SL: ",
         buySL,
         " | Ticket: ",
         buyStopTicket
      );
   }
   else
   {
      Print(
         "BUY STOP failed. Error: ",
         GetLastError()
      );
   }

   // ---------------------------------------------------------------
   // Place SELL STOP
   // ---------------------------------------------------------------
   bool sellPlaced = trade.SellStop(
      Lots,
      sellEntry,
      _Symbol,
      sellSL,
      0.0,
      ORDER_TIME_GTC,
      0,
      "XAU Breakout SELL"
   );

   if(sellPlaced)
   {
      sellStopTicket = trade.ResultOrder();

      Print(
         "SELL STOP placed | Entry: ",
         sellEntry,
         " | SL: ",
         sellSL,
         " | Ticket: ",
         sellStopTicket
      );
   }
   else
   {
      Print(
         "SELL STOP failed. Error: ",
         GetLastError()
      );
   }

   state = STATE_WAITING;
   trailingActive = false;
}

//-------------------------------------------------------------------
// MANAGE ACTIVE POSITION
//-------------------------------------------------------------------
void ManagePosition()
{
   ulong ticket = GetOurPositionTicket();

   if(ticket == 0)
      return;

   if(!PositionSelectByTicket(ticket))
      return;

   long positionType =
      PositionGetInteger(POSITION_TYPE);

   double entryPrice =
      PositionGetDouble(POSITION_PRICE_OPEN);

   double currentSL =
      PositionGetDouble(POSITION_SL);

   double bid =
      SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double ask =
      SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   // ===============================================================
   // BUY POSITION
   // ===============================================================
   if(positionType == POSITION_TYPE_BUY)
   {
      state = STATE_BUY;

      double profitDistance = bid - entryPrice;

      // ------------------------------------------------------------
      // Activate trailing after +$0.50
      // ------------------------------------------------------------
      if(profitDistance >= BreakevenTrigger)
      {
         trailingActive = true;

         double newSL;

         // First move to BE
         if(currentSL < entryPrice)
         {
            newSL = NormalizePrice(entryPrice);

            ModifyPositionSL(ticket, newSL);
         }

         // ---------------------------------------------------------
         // Dynamic trailing
         // ---------------------------------------------------------
         newSL = NormalizePrice(bid - TrailingDistance);

         // Never move SL backwards
         if(newSL > currentSL && newSL > entryPrice)
         {
            ModifyPositionSL(ticket, newSL);
         }
      }
   }

   // ===============================================================
   // SELL POSITION
   // ===============================================================
   else if(positionType == POSITION_TYPE_SELL)
   {
      state = STATE_SELL;

      double profitDistance = entryPrice - ask;

      // ------------------------------------------------------------
      // Activate trailing after +$0.50
      // ------------------------------------------------------------
      if(profitDistance >= BreakevenTrigger)
      {
         trailingActive = true;

         double newSL;

         // First move to BE
         if(currentSL > entryPrice || currentSL == 0)
         {
            newSL = NormalizePrice(entryPrice);

            ModifyPositionSL(ticket, newSL);
         }

         // ---------------------------------------------------------
         // Dynamic trailing
         // ---------------------------------------------------------
         newSL = NormalizePrice(ask + TrailingDistance);

         // Never move SL backwards
         if((currentSL == 0 || newSL < currentSL) &&
            newSL < entryPrice)
         {
            ModifyPositionSL(ticket, newSL);
         }
      }
   }
}

//-------------------------------------------------------------------
// MODIFY POSITION SL
//-------------------------------------------------------------------
void ModifyPositionSL(
   ulong ticket,
   double newSL
)
{
   if(!PositionSelectByTicket(ticket))
      return;

   double currentTP =
      PositionGetDouble(POSITION_TP);

   if(!trade.PositionModify(
      ticket,
      newSL,
      currentTP
   ))
   {
      Print(
         "Failed to modify SL. Error: ",
         GetLastError()
      );
   }
}

//-------------------------------------------------------------------
// CANCEL OPPOSITE PENDING ORDER
//-------------------------------------------------------------------
void CancelOppositeOrders()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);

      if(ticket == 0)
         continue;

      if(!OrderSelect(ticket))
         continue;

      string symbol =
         OrderGetString(ORDER_SYMBOL);

      long magic =
         OrderGetInteger(ORDER_MAGIC);

      ENUM_ORDER_TYPE type =
         (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);

      if(symbol != _Symbol)
         continue;

      if(magic != (long)MagicNumber)
         continue;

      if(type == ORDER_TYPE_BUY_STOP ||
         type == ORDER_TYPE_SELL_STOP)
      {
         if(!trade.OrderDelete(ticket))
         {
            Print(
               "Failed to delete pending order: ",
               ticket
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
}

//-------------------------------------------------------------------
// CHECK POSITIONS
//-------------------------------------------------------------------
bool HasOurPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket =
         PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      string symbol =
         PositionGetString(POSITION_SYMBOL);

      long magic =
         PositionGetInteger(POSITION_MAGIC);

      if(symbol == _Symbol &&
         magic == (long)MagicNumber)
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
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket =
         PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      string symbol =
         PositionGetString(POSITION_SYMBOL);

      long magic =
         PositionGetInteger(POSITION_MAGIC);

      if(symbol == _Symbol &&
         magic == (long)MagicNumber)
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
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket =
         OrderGetTicket(i);

      if(ticket == 0)
         continue;

      if(!OrderSelect(ticket))
         continue;

      string symbol =
         OrderGetString(ORDER_SYMBOL);

      long magic =
         OrderGetInteger(ORDER_MAGIC);

      ENUM_ORDER_TYPE type =
         (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);

      if(symbol != _Symbol)
         continue;

      if(magic != (long)MagicNumber)
         continue;

      if(type == ORDER_TYPE_BUY_STOP ||
         type == ORDER_TYPE_SELL_STOP)
      {
         return true;
      }
   }

   return false;
}

//-------------------------------------------------------------------
// CHECK MINIMUM STOP DISTANCE
//-------------------------------------------------------------------
bool CheckStopDistance(double price)
{
   long stopsLevel =
      SymbolInfoInteger(
         _Symbol,
         SYMBOL_TRADE_STOPS_LEVEL
      );

   double point =
      SymbolInfoDouble(
         _Symbol,
         SYMBOL_POINT
      );

   double minDistance =
      stopsLevel * point;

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

   if(price > ask)
      distance = price - ask;
   else
      distance = bid - price;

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