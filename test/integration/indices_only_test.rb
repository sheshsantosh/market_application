# frozen_string_literal: true

require "test_helper"

class IndicesOnlyTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as(@user)
    @account = @user.trading_account || Account.default_account
    MarketDataService.seed_initial_data!
  end

  test "application only contains Nifty 50 and Sensex instruments" do
    # Verify no commodities or equities exist in database
    assert_equal 0, Instrument.where(instrument_type: %w[commodity equity]).count
    assert_equal 0, Instrument.where(exchange: "MCX").count

    # Verify only NIFTY 50 and SENSEX exist as core indices
    base_indices = Instrument.indices.pluck(:symbol).reject { |s| s == "INDIA VIX" }.sort
    assert_equal ["NIFTY 50", "SENSEX"], base_indices
    assert_nil Instrument.find_by(symbol: "BANKNIFTY")

    # Verify option underlyings are strictly NIFTY 50 or SENSEX (BANKNIFTY options removed)
    option_underlyings = Instrument.options.pluck(:underlying_symbol).uniq.sort
    assert_equal ["NIFTY 50", "SENSEX"], option_underlyings
    assert_equal 0, Instrument.where(underlying_symbol: "BANKNIFTY").count
  end

  test "trading terminal UI renders only Nifty and Sensex options tabs and buttons" do
    get root_path(tab: "scalper")
    assert_response :success

    # Ticker header contains Nifty and Sensex
    assert_select "span.index-name", text: "NIFTY 50"
    assert_select "span.index-name", text: "SENSEX"
    assert_select "span.index-name", text: /BANK/i, count: 0

    # No MCX or Gold tickers or buttons
    assert_select "span.index-name", text: /GOLD/i, count: 0
    assert_select "a.watchlist-tab", text: /MCX/i, count: 0
    assert_select "a.watchlist-tab", text: /Equities/i, count: 0
    assert_select "a.watchlist-tab", text: /Bank Nifty/i, count: 0

    # Scalper target market contains only NIFTY 50, SENSEX (BANKNIFTY removed)
    assert_select ".scalper-hero button", text: /NIFTY 50/
    assert_select ".scalper-hero button", text: /SENSEX/
    assert_select ".scalper-hero button", text: /BANKNIFTY/i, count: 0
    assert_select ".scalper-hero button", text: /GOLD/i, count: 0
  end

  test "scalper enforces strict schedule for Nifty (Mon Tue Fri) and Sensex (Wed Thu) and rejects BankNifty" do
    # Monday: NIFTY 50 allowed, SENSEX & BANKNIFTY disallowed
    travel_to Time.zone.parse("2026-10-19 10:30:00") do
      nifty_trade = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_not_nil nifty_trade
      assert_equal "NIFTY 50", nifty_trade.underlying_symbol
      @account.scalper_trades.destroy_all

      bn_trade = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: "BANKNIFTY")
      assert_nil bn_trade, "Bank Nifty trades should be disallowed"

      sx_blocked = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: "SENSEX")
      assert_nil sx_blocked, "SENSEX must not trade on Monday (NIFTY 50 only)"
    end

    # Wednesday: SENSEX allowed, NIFTY 50 disallowed
    travel_to Time.zone.parse("2026-10-21 10:30:00") do
      @account.scalper_trades.destroy_all
      nifty_blocked = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_nil nifty_blocked, "NIFTY 50 must not trade on Wednesday (SENSEX only)"

      sx_trade = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: "SENSEX")
      assert_not_nil sx_trade
      assert_equal "SENSEX", sx_trade.underlying_symbol
    end
  end
end
