# frozen_string_literal: true

require "test_helper"

class LiveMcxTradingTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(
      email_address: "mcx_trader@example.com",
      password: "password123",
      password_confirmation: "password123"
    )
    post session_path, params: { email_address: @user.email_address, password: "password123" }
    MarketDataService.seed_initial_data!
    LiveMcxService.sync_live_mcx!(force: true)
    @account = @user.trading_account || Account.default_account
    @gold = Instrument.find_by!(symbol: "GOLD")
  end

  test "can view MCX Gold market in trading terminal" do
    get root_path(category: "mcx")
    assert_response :success
    assert_select "span.active-symbol", text: "GOLD"
    assert_select "span.active-badge", text: "MCX"
    assert_select "div", text: /MCX Fast Trade/
    assert_select "a.watchlist-tab.active", text: /MCX Gold/
    assert_select "span#gold-ltp"
  end

  test "can retrieve candlestick candles for Gold" do
    get candles_instrument_path(@gold, timeframe: "5m", count: 20)
    assert_response :success
    candles = JSON.parse(response.body)
    assert_kind_of Array, candles
    assert candles.size >= 5
    assert candles.last["close"] > 0
  end

  test "can execute live buy and sell orders on Gold MCX and track open position" do
    assert_difference -> { @account.orders.count }, 1 do
      post orders_path, params: {
        order: {
          instrument_id: @gold.id,
          transaction_type: "BUY",
          order_type: "MARKET",
          product_type: "MIS",
          quantity: 1
        }
      }
    end

    assert_redirected_to root_path(instrument_id: @gold.id, tab: "orders")
    follow_redirect!
    assert_response :success

    pos = @account.positions.open_positions.find_by(instrument: @gold)
    assert_not_nil pos, "Should have open position for GOLD"
    assert_equal 1, pos.quantity
    assert_equal "BUY", pos.side
    assert pos.current_value > 0

    # Test MCX position filter
    get root_path(tab: "positions", index_filter: "MCX")
    assert_response :success
    assert_select "tr#pos-row-#{pos.id}"
    assert_select "strong", text: "GOLD"

    # Test square off position
    post square_off_position_path(pos)
    assert_redirected_to root_path(tab: "positions")
    pos.reload
    assert_equal 0, pos.quantity
    assert_not pos.open?
  end

  test "market tick includes live gold price" do
    post market_tick_path
    assert_response :success
    json = JSON.parse(response.body)
    assert json["indices"].key?("gold")
    assert json["indices"]["gold"]["price"] > 0
  end
end
