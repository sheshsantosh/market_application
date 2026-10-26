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
        i.lot_size = 25
      end

      @ce = Instrument.find_or_create_by!(symbol: "NIFTY 24200 CE") do |i|
        i.name = "Nifty 24200 CE"
        i.instrument_type = "option_ce"
        i.underlying_symbol = "NIFTY 50"
        i.strike_price = 24200.0
        i.exchange = "NSE"
        i.last_price = 90.0
        i.previous_close = 88.0
        i.lot_size = 25
      end

      @pe = Instrument.find_or_create_by!(symbol: "NIFTY 24200 PE") do |i|
        i.name = "Nifty 24200 PE"
        i.instrument_type = "option_pe"
        i.underlying_symbol = "NIFTY 50"
        i.strike_price = 24200.0
        i.exchange = "NSE"
        i.last_price = 85.0
        i.previous_close = 82.0
        i.lot_size = 25
      end

      # Create Gold MCX instrument
      @gold = Instrument.find_or_create_by!(symbol: "GOLD") do |i|
        i.name = "MCX Gold 1kg Futures"
        i.instrument_type = "commodity"
        i.exchange = "MCX"
        i.segment = "COMMODITY"
        i.last_price = 122600.0
        i.previous_close = 122000.0
        i.lot_size = 1
        i.tick_size = 1.0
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
      assert_equal 11.0, status[:points_gained] # 186 - (185 - 10) = 11.0
    end

    test "check_live_status detects stop loss exit when sl is breached" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 185.0
      sl = 170.0

      # Live CE is 84.0, PE is 84.0 -> combined = 168.0 (<= 170.0 SL)
      status = service.check_live_status(84.0, 84.0, target, sl)

      assert_equal "EXECUTE_EXIT_STOP_LOSS", status[:status]
      assert_equal 7.0, status[:points_lost] # (170 + 5) - 168 = 7.0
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
      assert trade.points_pnl > 0
      assert trade.realized_pnl > 0

      ce_pos.reload
      pe_pos.reload
      assert_equal 0, ce_pos.quantity
      assert_equal 0, pe_pos.quantity
    end

    test "can scalp Gold MCX with 10 points target and 5 points stop loss" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "GOLD")
      assert_not_nil trade
      assert trade.active?
      assert_equal "GOLD", trade.underlying_symbol
      assert_equal 122600.0, trade.combined_entry_price.to_f
      assert_equal 122610.0, trade.take_profit_target.to_f # +10 points
      assert_equal 122595.0, trade.stop_loss_limit.to_f    # -5 points

      gold_pos = @account.positions.find_by(instrument: @gold)
      assert_not_nil gold_pos
      assert gold_pos.open?
      assert_equal 1, gold_pos.quantity

      # Target hit: Gold rises to 122612.0
      @gold.update!(last_price: 122612.0)
      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert_equal "PROFIT_EXIT", trade.status
      assert_equal 10.0, trade.points_pnl.to_f
      assert_equal 10.0, trade.realized_pnl.to_f

      gold_pos.reload
      assert_equal 0, gold_pos.quantity
    end

    test "strike selection prevents low-priced strike conflict with 5-point SL" do
      # If CE has low price (e.g. 4.0), it should not be entered
      @ce.update!(last_price: 4.0)
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_nil trade, "Trade should be rejected when option premium is lower than or near 5-point SL"
    end

    test "enforces trading hours for indices and gold" do
      # 10:00 AM (Indices Morning window)
      travel_to Time.zone.parse("2026-10-21 10:00:00") do
        # Indices allowed
        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_not_nil trade

        # Reset active trade
        @account.scalper_trades.destroy_all

        # Gold NOT allowed in morning
        gold_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "GOLD", enforce_trading_hours: true)
        assert_nil gold_trade, "Gold should not trade in the morning"
      end

      # 8:00 PM (Gold Evening window)
      travel_to Time.zone.parse("2026-10-21 20:00:00") do
        @account.scalper_trades.destroy_all

        # Indices NOT allowed at night
        idx_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil idx_trade, "Indices should not trade in the evening"

        # Gold allowed at night
        gold_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "GOLD", enforce_trading_hours: true)
        assert_not_nil gold_trade
        assert_equal "GOLD", gold_trade.underlying_symbol
      end

      # 4:00 PM (Outside all trading windows)
      travel_to Time.zone.parse("2026-10-21 16:00:00") do
        @account.scalper_trades.destroy_all

        idx_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil idx_trade, "No trades allowed in pause between 3:30 PM and 6:00 PM"

        gold_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "GOLD", enforce_trading_hours: true)
        assert_nil gold_trade, "No trades allowed in pause between 3:30 PM and 6:00 PM"
      end
    end
  end
end
