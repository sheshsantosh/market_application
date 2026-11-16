# frozen_string_literal: true

require "test_helper"

class OrdersAndPositionsCurrentDayTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as(@user)
    @account = @user.trading_account || Account.default_account
    MarketDataService.seed_initial_data!
    @nifty = Instrument.find_by!(symbol: "NIFTY 50")
    @opt1 = Instrument.find_or_create_by!(symbol: "NIFTY TEST CE") do |i|
      i.name = "NIFTY TEST CE"
      i.instrument_type = "option_ce"
      i.underlying_symbol = "NIFTY 50"
      i.strike_price = 25000.0
      i.exchange = "NSE"
      i.last_price = 100.0
      i.lot_size = 65
    end
    @opt2 = Instrument.find_or_create_by!(symbol: "NIFTY TEST PE") do |i|
      i.name = "NIFTY TEST PE"
      i.instrument_type = "option_pe"
      i.underlying_symbol = "NIFTY 50"
      i.strike_price = 25000.0
      i.exchange = "NSE"
      i.last_price = 120.0
      i.lot_size = 65
    end
  end

  test "orders tab shows only current day orders by default and preserves previous day orders in database" do
    # Create yesterday's order
    yesterday_order = @account.orders.create!(
      instrument: @opt1,
      order_type: "MARKET",
      transaction_type: "BUY",
      product_type: "MIS",
      quantity: 65,
      price: 100.0,
      status: "EXECUTED",
      created_at: 1.day.ago,
      updated_at: 1.day.ago
    )

    # Create today's order
    today_order = @account.orders.create!(
      instrument: @opt2,
      order_type: "MARKET",
      transaction_type: "BUY",
      product_type: "MIS",
      quantity: 65,
      price: 120.0,
      status: "EXECUTED",
      created_at: Time.current,
      updated_at: Time.current
    )

    # 1. Default request shows ONLY today's order
    get root_path(tab: "orders")
    assert_response :success

    assert_select "td", text: today_order.order_id, count: 1
    assert_select "td", text: yesterday_order.order_id, count: 0

    # 2. Database records are NOT deleted
    assert Order.exists?(yesterday_order.id), "Previous day order must remain safely in the database"
    assert Order.exists?(today_order.id)

    # 3. Viewing all history shows both
    get root_path(tab: "orders", date_filter: "all")
    assert_response :success
    assert_select "td", text: today_order.order_id, count: 1
    assert_select "td", text: yesterday_order.order_id, count: 1
  end

  test "positions tab shows only current day positions by default and preserves previous day positions" do
    # Create yesterday's closed position
    yesterday_pos = @account.positions.create!(
      instrument: @opt1,
      product_type: "MIS",
      quantity: 0,
      buy_quantity: 65,
      sell_quantity: 65,
      average_buy_price: 100.0,
      average_sell_price: 110.0,
      realized_pnl: 650.0,
      created_at: 2.days.ago,
      updated_at: 1.day.ago
    )

    # Create today's open position
    today_pos = @account.positions.create!(
      instrument: @opt2,
      product_type: "MIS",
      quantity: 65,
      buy_quantity: 65,
      sell_quantity: 0,
      average_buy_price: 120.0,
      average_sell_price: 0.0,
      realized_pnl: 0.0,
      created_at: Time.current,
      updated_at: Time.current
    )

    # 1. Default request shows ONLY today's position
    get root_path(tab: "positions")
    assert_response :success

    assert_select "tr#pos-row-#{today_pos.id}", count: 1
    assert_select "tr#pos-row-#{yesterday_pos.id}", count: 0
    # Closed positions from yesterday should not appear in today's closed list
    assert_select "td", text: @opt1.symbol, count: 0

    # 2. Database records are NOT deleted
    assert Position.exists?(yesterday_pos.id), "Previous day position must remain safely in the database"
    assert Position.exists?(today_pos.id)

    # 3. Viewing all history shows both
    get root_path(tab: "positions", date_filter: "all")
    assert_response :success
    assert_select "tr#pos-row-#{today_pos.id}", count: 1
    assert_select "td", text: @opt1.symbol, count: 1
  end
end
