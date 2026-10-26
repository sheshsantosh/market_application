# ⚡ Nifty & Sensex Trading Terminal

A high-performance, dark-theme Indian Market Trading Terminal built with **Ruby on Rails 8**, **Hotwire (Stimulus & Turbo)**, and **TradingView Lightweight Charts**.

Specialized for trading **NIFTY 50**, **BSE SENSEX**, **BANK NIFTY**, **Options Chain (CE / PE Derivatives)**, and top Indian equities (Reliance, HDFC Bank, TCS, Infosys, etc.) with a **₹10,00,000 (10 Lakhs INR)** virtual margin paper trading engine.

---

## 🌟 Key Features

1. **Global Market Tickers**:
   - Real-time live quotes for **NIFTY 50**, **SENSEX**, and **BANK NIFTY**.
   - Tick-by-tick price flashes (green for price up, red for price down).
   - Day High, Low, Open, Previous Close, and % Change.

2. **Interactive TradingView Candlestick Charts**:
   - Integrated with official **TradingView Lightweight Charts** (v5.2.1).
   - Timeframe switching: `1m`, `5m`, `15m`, `1D`.
   - Volume histogram sub-chart with color matching.
   - Live forming candle updates as market ticks occur.

3. **NIFTY 50 & SENSEX Option Chain (CE / PE)**:
   - Full Option Matrix with Call & Put Greeks, Open Interest (OI), Volume, and Implied Volatility (IV).
   - Theoretical Option Pricing powered by the **Black-Scholes Model**.
   - Automatic highlighting for **At-The-Money (ATM)** and **In-The-Money (ITM)** strikes.
   - One-Click **[B]** (Buy) and **[S]** (Sell) instant modal popup directly from the option chain table.

4. **Fast Order Execution & Order Book**:
   - Support for **MARKET**, **LIMIT**, and **STOP-LOSS (SL)** orders.
   - Product Types:
     - **Intraday (MIS)**: 5x leverage / 20% margin requirement.
     - **Delivery (CNC)**: 100% margin for equity holding.
   - Automatic lot sizing (`25` for Nifty, `10` for Sensex, `15` for Bank Nifty).
   - Real-time margin calculator validating order affordability.
   - Cancel / Modify open pending orders.

5. **Positions & Portfolio Tracking**:
   - Real-time **Mark-to-Market (MTM) P&L** calculation.
   - Realized vs. Unrealized Profit & Loss.
   - One-Click **"Square Off"** for single positions.
   - One-Click **"Square Off All"** panic/exit button.
   - Equity delivery **Holdings (CNC)** portfolio with ROI %.

6. **Market Depth (5-Level DOM)**:
   - Level 2 Order Book showing best 5 Bids and 5 Asks with order counts, volume, and buy/sell pressure percentage.

7. **Extensible Broker API Architecture**:
   - Comes out-of-the-box with a built-in realistic tick simulation engine (`MarketSimulatorService`).
   - Clean Service layer (`OrderExecutionService`, `MarketDataService`, `YahooFinanceService`) designed for real-time market data streaming and order processing.

---

## 🚀 Getting Started

### Prerequisites
- **Ruby**: `3.2.2` (managed via rbenv)
- **Rails**: `8.1.2`
- **SQLite3**

### Running the Application

1. **Prepare and Seed Database**:
   ```bash
   bin/rails db:prepare
   bin/rails db:seed
   ```

2. **Start the Rails Server**:
   ```bash
   bin/rails server
   ```

3. **Open in Browser**:
   Visit [http://localhost:3000](http://localhost:3000).

---

## 🔐 Authentication & Access Control

Anyone visiting the app is redirected to the sign-in screen before accessing the trading terminal.

- **Default Demo Account**:
  - **Email**: `trader@nifty.com`
  - **Password**: `password123`
- **Sign Up / Registration**: Users can also click **"Create One"** (`/registration/new`) to register a new account and immediately receive a personal ₹10,00,000 demo paper trading wallet.
- **Logout**: A **Logout** button is present in the top-right header of the trading terminal.

---

## 📈 Live Market Data Feed (Yahoo Finance Direct - 100% Free)

The application streams real-time Indian stock market quotes directly from the National Stock Exchange of India (NSE) and Bombay Stock Exchange (BSE) via Yahoo Finance:
* **Zero Configuration**: No API keys, no broker accounts, and no KYC required.
* **Live Indices**: NIFTY 50 (`^NSEI`), SENSEX (`^BSESN`), and BANKNIFTY (`^NSEBANK`).
* **Live Equities**: Reliance, HDFC Bank, ICICI Bank, Infosys, TCS, ITC, L&T, SBI, Bharti Airtel, Tata Motors.
* **Live Option Chain**: Real-time NIFTY and SENSEX Option Chains centered on real ATM strikes with Black-Scholes dynamic pricing.
* **Candlestick Charts**: Real 5-minute historical candles rendered via TradingView Lightweight Charts.
* **Toggle to Simulator**: You can toggle between live market quotes and the local paper trading simulator anytime using the header toggle button.

---

## 🛠️ Architecture & Core Files

- **`app/models/account.rb`**: Paper trading account, available margin, used margin, and P&L ledger.
- **`app/models/instrument.rb`**: Instruments model for Indices, Equities, and Options with 5-level DOM generator.
- **`app/models/order.rb`**: Order model with validations, lot size checks, and states.
- **`app/models/position.rb`**: Position netting, long/short MTM P&L calculations.
- **`app/services/options_pricing_service.rb`**: Black-Scholes formula calculation for Call & Put premiums and Greeks.
- **`app/services/market_data_service.rb`**: Seeding Indian market instruments, tick simulation, and candlestick provider.
- **`app/services/order_execution_service.rb`**: Order matching, margin verification, position updates, and square-off logic.
- **`app/javascript/controllers/chart_controller.js`**: TradingView Lightweight Charts Stimulus controller.
- **`app/javascript/controllers/live_market_controller.js`**: Real-time tick generator and DOM updater.
- **`app/javascript/controllers/order_form_controller.js`**: Order placement UI, quick lot selector, and margin estimator.
- **`app/assets/stylesheets/trading_terminal.css`**: Zerodha Kite / TradingView dark theme styling.
