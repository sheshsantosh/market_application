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

  test "can view BANKNIFTY option chain" do
    get option_chain_path(underlying: "BANKNIFTY")
    assert_response :success
    assert_select "span", text: /BANKNIFTY SPOT/
    assert_select "table.oc-table tbody tr.oc-row"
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
    assert json["indices"]["banknifty"]["price"] > 0
    assert json["indices"]["sensex"]["price"] > 0
    assert json["instruments"].any? { |i| i["symbol"].include?("BANKNIFTY") }
  end

  test "can view scalper tab without any syntax or render error" do
    get root_path(tab: "scalper")
    assert_response :success
    assert_select "h2", text: /Strict Non-Directional Straddle Scalper/
    assert_select "span", text: /1:2 Risk-Reward \(10 Target \/ 5 SL\)/
    assert_select "h3", text: /20 EMA Pullback & RSI \(14\) Strong Zone Indicator/
    assert_select "span", text: /Delta ~0\.55–0\.65 \(1-Strike ITM\)/
    assert_select "span", text: /Target: \+10 pts \| SL: -5 pts/
    assert_select "h4", text: /The 3 High-Probability Filters/
    assert_select "span", text: /1\. Volume Spurt Filter/
    assert_select "span", text: /2\. Trend Harmony Filter/
    assert_select "span", text: /3\. VIX Sweet Spot/
    assert_select "details.json-viewer-details summary", text: /View Live Zone Indicator Service JSON Output/
  end

  test "can query scalper zone_analysis json endpoint" do
    get scalper_zone_analysis_path(underlying: "NIFTY 50")
    assert_response :success
    json = JSON.parse(response.body)
    assert_includes %w[WAIT TRIGGER_TRADE], json["status"]
    assert json["strategy_rules"]["target_points"] == 10.0
    assert json["strategy_rules"]["stop_loss_points"] == 5.0
    assert json["suggested_call_strike"].present?
    assert json["suggested_put_strike"].present?
    assert json["high_probability_filters"].present?
    assert json["high_probability_filters"]["volume_spurt"].present?
    assert json["high_probability_filters"]["trend_harmony"].present?
    assert json["high_probability_filters"]["vix_sweet_spot"].present?
  end

  test "can view positions and terminal tabs" do
    get root_path(tab: "positions")
    assert_response :success
    assert_select "th", text: "Buy Price"
    assert_select "th", text: "Sell Price"

    get root_path(tab: "terminal")
    assert_response :success
  end
end

