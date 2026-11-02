# frozen_string_literal: true

require "test_helper"

module OptionsAlgo
  class StrictScalperServiceTest < ActiveSupport::TestCase
    include ActiveSupport::Testing::TimeHelpers

    setup do
      @user = User.create!(
        email_address: "scalper_test_#{SecureRandom.hex(4)}@example.com",
        password: "password123",
        password_confirmation: "password123"
      )
      @account = @user.trading_account

      # Create underlying index and ATM options
      @nifty = Instrument.find_or_create_by!(symbol: "NIFTY 50") do |i|
        i.name = "Nifty 50 Index"
        i.instrument_type = "index"
        i.exchange = "NSE"
        i.last_price = 24210.0
        i.previous_close = 24150.0
        i.lot_size = 65
      end

      @ce = Instrument.find_or_create_by!(symbol: "NIFTY 24200 CE") do |i|
        i.name = "Nifty 24200 CE"
        i.instrument_type = "option_ce"
        i.underlying_symbol = "NIFTY 50"
        i.strike_price = 24200.0
        i.exchange = "NSE"
        i.last_price = 90.0
        i.previous_close = 88.0
        i.lot_size = 65
      end

      @pe = Instrument.find_or_create_by!(symbol: "NIFTY 24200 PE") do |i|
        i.name = "Nifty 24200 PE"
        i.instrument_type = "option_pe"
        i.underlying_symbol = "NIFTY 50"
        i.strike_price = 24200.0
        i.exchange = "NSE"
        i.last_price = 85.0
        i.previous_close = 82.0
        i.lot_size = 65
      end
    end

    test "generate_trade_plan sets strict 10 points target and 5 points stop loss" do
      service = StrictScalperService.new(24210.0, 90.0, 85.0, step: 50.0)
      plan = service.generate_trade_plan

      assert_includes plan[:strategy], "Strict 1:2 Scalper"
      assert_equal 24200.0, plan[:strike_price]
      assert_equal 175.0, plan[:combined_entry_price]
      assert_equal 185.0, plan[:take_profit_target] # 175 + 10
      assert_equal 170.0, plan[:stop_loss_limit]    # 175 - 5
    end

    test "check_live_status detects profit exit when target is reached" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 185.0
      sl = 170.0

      # Live CE is 96.0, PE is 90.0 -> combined = 186.0 (>= 185.0 target)
      status = service.check_live_status(96.0, 90.0, target, sl)

      assert_equal "EXECUTE_EXIT_PROFIT", status[:status]
      assert_equal 10.0, status[:points_gained] # Strict +10 points bracket order limit fill
    end

    test "check_live_status detects stop loss exit when sl is breached" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 185.0
      sl = 170.0

      # Live CE is 84.0, PE is 84.0 -> combined = 168.0 (<= 170.0 SL)
      status = service.check_live_status(84.0, 84.0, target, sl)

      assert_equal "EXECUTE_EXIT_STOP_LOSS", status[:status]
      assert_equal 5.0, status[:points_lost] # Strict -5 points bracket order stop loss fill
    end

    test "check_live_status holds position while within target and stop loss" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 185.0
      sl = 170.0

      # Live CE is 91.0, PE is 86.0 -> combined = 177.0
      status = service.check_live_status(91.0, 86.0, target, sl)

      assert_equal "HOLD_POSITION", status[:status]
      assert_equal 177.0, status[:current_combined_value]
    end

    test "automated straddle trigger enters trade and automatically monitors exit" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_not_nil trade
      assert trade.active?
      assert_equal 175.0, trade.combined_entry_price.to_f
      assert_equal 185.0, trade.take_profit_target.to_f
      assert_equal 170.0, trade.stop_loss_limit.to_f

      ce_pos = @account.positions.find_by(instrument: @ce)
      pe_pos = @account.positions.find_by(instrument: @pe)
      assert_not_nil ce_pos
      assert_not_nil pe_pos
      assert ce_pos.open?
      assert pe_pos.open?

      # Target hit (CE rises to 97.0, PE to 90.0 -> total 187.0 >= 185.0)
      @ce.update!(last_price: 97.0)
      @pe.update!(last_price: 90.0)

      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert_equal "PROFIT_EXIT", trade.status
      assert trade.profit_exit?
      assert_equal 10.0, trade.points_pnl
      assert_equal 650.0, trade.realized_pnl

      ce_pos.reload
      pe_pos.reload
      assert_equal 0, ce_pos.quantity
      assert_equal 0, pe_pos.quantity
    end

    test "automated straddle monitors stop loss and limits loss strictly to -5 points" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_not_nil trade
      assert trade.active?

      # Stop loss hit (combined price drops below 170.0 SL, e.g. CE=80, PE=85 -> 165)
      @ce.update!(last_price: 80.0)
      @pe.update!(last_price: 85.0)

      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert_equal "STOP_LOSS_EXIT", trade.status
      assert trade.stop_loss_exit?
      assert_equal(-5.0, trade.points_pnl)
      assert_equal(-325.0, trade.realized_pnl)
    end

    test "strike selection prevents low-priced strike conflict with 5-point SL" do
      # If CE has low price (e.g. 4.0), it should not be entered
      @ce.update!(last_price: 4.0)
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_nil trade, "Trade should be rejected when option premium is lower than or near 5-point SL"
    end

    test "strictly limits trades to 5 per day across account" do
      start_of_day = Time.current.in_time_zone("Asia/Kolkata").beginning_of_day

      # Create 5 completed trades for today
      5.times do |i|
        @account.scalper_trades.create!(
          underlying_symbol: "NIFTY 50",
          strike_price: 24200.0,
          status: "PROFIT_EXIT",
          combined_entry_price: 175.0,
          take_profit_target: 185.0,
          stop_loss_limit: 170.0,
          ce_instrument: @ce,
          pe_instrument: @pe,
          points_pnl: 10.0,
          realized_pnl: 250.0,
          quantity: 25,
          created_at: start_of_day + (i + 1).hours,
          exited_at: start_of_day + (i + 1).hours + 2.minutes
        )
      end

      assert_equal 5, StrictScalperService.today_trades_count(@account)
      assert StrictScalperService.daily_trade_limit_reached?(@account)
      assert_equal 0, StrictScalperService.daily_trades_remaining(@account)

      # 6th trade must be rejected
      sixth_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_nil sixth_trade, "6th trade of the day must be blocked by the strict 5-trades/day cap"
    end

    test "accurately matches executed strike price with live chart spot price" do
      # Set Nifty spot to 22627.05 -> Ideal ATM strike is 22650
      @nifty.update!(last_price: 22627.05)
      step = 50.0
      expected_strike = (22627.05 / step).round * step
      assert_equal 22650.0, expected_strike

      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_not_nil trade
      assert_equal 22650.0, trade.strike_price, "Trade strike price must match live spot price at execution time"
      assert_equal 22650.0, trade.ce_instrument.strike_price
      assert_equal 22650.0, trade.pe_instrument.strike_price
    end

    test "allows continuous trading at mid-day without morning or afternoon lockout" do
      # 12:00 PM (Previously paused under old split schedule)
      travel_to Time.zone.parse("2026-10-21 12:00:00") do
        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_not_nil trade, "Indices must be allowed to trade continuously through mid-day (12:00 PM) without split session locks"
        assert trade.active?
      end
    end

    test "enforces trading hours for indices" do
      # 10:00 AM (Indices Open window)
      travel_to Time.zone.parse("2026-10-21 10:00:00") do
        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_not_nil trade
      end

      # 8:00 PM (Outside trading window)
      travel_to Time.zone.parse("2026-10-21 20:00:00") do
        @account.scalper_trades.destroy_all
        idx_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil idx_trade, "Indices should not trade in the evening"
      end

      # 4:00 PM (Outside trading window)
      travel_to Time.zone.parse("2026-10-21 16:00:00") do
        @account.scalper_trades.destroy_all
        idx_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil idx_trade, "No trades allowed after 3:30 PM"
      end
    end
  end
end
