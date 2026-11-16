require "test_helper"

class OptionChainTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(
      email_address: "trader_test@example.com",
      password: "password123",
      password_confirmation: "password123"
    )
    post session_path, params: { email_address: @user.email_address, password: "password123" }
    MarketDataService.seed_initial_data!
  end

  test "can view NIFTY 50 option chain" do
    get option_chain_path(underlying: "NIFTY 50")
    assert_response :success
    assert_select "span", text: /NIFTY 50 SPOT/
    assert_select "table.oc-table tbody tr.oc-row"
  end

  test "BANKNIFTY is removed from option chain and defaults to NIFTY 50" do
    get option_chain_path(underlying: "BANKNIFTY")
    assert_response :success
    assert_select "span", text: /NIFTY 50 SPOT/
    assert_select "a", text: "BANKNIFTY", count: 0
  end

  test "can view SENSEX option chain" do
    get option_chain_path(underlying: "SENSEX")
    assert_response :success
    assert_select "span", text: /SENSEX SPOT/
    assert_select "table.oc-table tbody tr.oc-row"
  end

  test "market tick updates option prices and maintains consistent changes" do
    post market_tick_path
    assert_response :success
    json = JSON.parse(response.body)
    assert json["indices"]["nifty"]["price"] > 0
    assert_nil json["indices"]["banknifty"]
    assert json["indices"]["sensex"]["price"] > 0
    assert json["instruments"].any? { |i| i["symbol"].include?("NIFTY") }
  end

  test "can view scalper tab without any syntax or render error" do
    get root_path(tab: "scalper", underlying: "NIFTY 50")
    assert_response :success
    assert_select "h2", text: /Strict Directional 1:2 Scalper/
    assert_select "span", text: /1:2 Risk-Reward \(\+8 Pts Target \/ -5 Pts SL\)/
    assert_select "h3", text: /20 EMA Pullback & RSI \(14\) Strong Zone Indicator/
    assert_select "span", text: /Delta ~0\.55–0\.65 \(1-Strike ITM\)/
    assert_select "h4", text: /The 3 High-Probability Filters/
    assert_select "span", text: /1\. Volume Spurt Filter/
    assert_select "span", text: /2\. Trend Harmony Filter/
    assert_select "span", text: /3\. VIX Sweet Spot/
    assert_select "details.json-viewer-details summary", text: /View Live Zone Indicator Service JSON Output/

    get root_path(tab: "scalper", underlying: "SENSEX")
    assert_response :success
    assert_select "span", text: /1:2 Risk-Reward \(\+20 Pts Target \/ -15 Pts SL\)/
  end

  test "can view performance tab with day-wise profit and loss breakdown" do
    get root_path(tab: "performance")
    assert_response :success
    assert_select "h2", text: /Scalper Algo Performance & Day-Wise P&L History/
    assert_select "h3", text: /Day-Wise Profit and Loss/
    assert_select "h3", text: /All Executed Trades/
  end

  test "can query scalper zone_analysis json endpoint" do
    get scalper_zone_analysis_path(underlying: "NIFTY 50")
    assert_response :success
    json = JSON.parse(response.body)
    assert_includes %w[WAIT TRIGGER_TRADE], json["status"]
    assert json["strategy_rules"]["target_points"] == 8.0
    assert json["strategy_rules"]["stop_loss_points"] == 5.0
    assert json["suggested_call_strike"].present?
    assert json["suggested_put_strike"].present?
    assert json["high_probability_filters"].present?
    assert json["high_probability_filters"]["volume_spurt"].present?
    assert json["high_probability_filters"]["trend_harmony"].present?
    assert json["high_probability_filters"]["vix_sweet_spot"].present?

    get scalper_zone_analysis_path(underlying: "SENSEX")
    assert_response :success
    sensex_json = JSON.parse(response.body)
    assert_equal 20.0, sensex_json["strategy_rules"]["target_points"]
    assert_equal 15.0, sensex_json["strategy_rules"]["stop_loss_points"]
  end

  test "reset action destroys all records and restores clean account balance" do
    # Create sample order, position, scalper trade, and holding
    account = @user.trading_account
    inst = Instrument.find_by(symbol: "NIFTY 50") || Instrument.first
    account.orders.create!(
      instrument: inst,
      order_id: "ORD_TEST_RESET",
      order_type: "MARKET",
      transaction_type: "BUY",
      product_type: "MIS",
      quantity: 65,
      price: 100.0,
      status: "EXECUTED"
    )
    account.positions.create!(
      instrument: inst,
      product_type: "MIS",
      quantity: 65,
      buy_quantity: 65,
      average_buy_price: 100.0
    )
    account.scalper_trades.create!(
      underlying_symbol: "NIFTY 50",
      strike_price: 22600.0,
      status: "PROFIT_EXIT",
      combined_entry_price: 150.0,
      take_profit_target: 160.0,
      stop_loss_limit: 145.0,
      quantity: 65
    )

    post reset_scalper_path
    assert_redirected_to root_path(tab: "scalper")

    account.reload
    assert_equal 0, account.orders.count
    assert_equal 0, account.positions.count
    assert_equal 0, account.scalper_trades.count
    assert_equal 0, account.holdings.count
    assert_equal 100_000.0, account.cash_balance.to_f
    assert_equal 0.0, account.realized_pnl.to_f
  end

  test "can view positions and terminal tabs" do
    get root_path(tab: "positions")
    assert_response :success
    assert_select "th", text: "Buy Price"
    assert_select "th", text: "Sell Price"

    get root_path(tab: "terminal")
    assert_response :success
  end

  test "notifications tab renders strictly latest 15 NSE BSE stock news records" do
    get root_path(tab: "notifications")
    assert_response :success
    assert_select "a.ws-tab-btn", text: /Notifications/
    assert_select "h2", text: /Live NSE & BSE Stock News Notifications/
    assert_select ".notifications-list .notification-card", maximum: 15, minimum: 1
    assert_select ".notifications-list .notification-card", count: 15

    get notifications_live_path
    assert_response :success
    json = JSON.parse(response.body)
    assert_equal 15, json["limit"]
    assert_equal 15, json["count"]
    assert_equal 15, json["news"].size
  end
end

