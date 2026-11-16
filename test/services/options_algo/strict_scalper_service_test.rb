# frozen_string_literal: true

require "test_helper"

module OptionsAlgo
  class StrictScalperServiceTest < ActiveSupport::TestCase
    include ActiveSupport::Testing::TimeHelpers

    setup do
      travel_to Time.zone.parse("2026-10-19 11:00:00") # Monday (NIFTY 50 scheduled day)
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
      @nifty.update!(last_price: 24210.0, previous_close: 24150.0)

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
      @ce.update!(last_price: 90.0, previous_close: 88.0, strike_price: 24200.0)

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
      @pe.update!(last_price: 85.0, previous_close: 82.0, strike_price: 24200.0)
    end

    teardown do
      travel_back
    end

    test "generate_trade_plan sets strict 10 points target and 5 points stop loss with 1 lot only" do
      service = StrictScalperService.new(24210.0, 90.0, 85.0, step: 50.0)
      plan = service.generate_trade_plan(direction: :call, entry_price: 90.0)

      assert_includes plan[:strategy], "Strict 1:2 Directional Scalper"
      assert_equal 24200.0, plan[:strike_price]
      assert_equal 90.0, plan[:entry_price]
      assert_equal 98.0, plan[:take_profit_target] # 90.0 + 8 pts = 98.0
      assert_equal 85.0, plan[:stop_loss_limit]     # 90.0 - 5 pts = 85.0
      assert_equal 1, plan[:lot_size], "Must strictly trade 1 lot only"
      assert_equal 8.0, plan[:target_points]
      assert_equal 5.0, plan[:sl_points]
    end

    test "check_live_status detects profit exit when target is reached" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 98.0 # +8 pts
      sl = 85.0     # -5 pts

      # Live LTP reaches 98.0 (>= 98.0 target)
      status = service.check_live_status(98.0, target, sl)

      assert_equal "EXECUTE_EXIT_PROFIT", status[:status]
      assert_equal 98.0, status[:current_value]
      assert_equal 8.0, status[:points_gained]
    end

    test "check_live_status detects profit exit when price surges above target (e.g. 104)" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 98.0 # +8 pts (entry was 90.0)
      sl = 85.0     # -5 pts

      # Live LTP surges to 104.0 (+14 pts gained)
      status = service.check_live_status(104.0, target, sl)

      assert_equal "EXECUTE_EXIT_PROFIT", status[:status]
      assert_equal 104.0, status[:current_value]
      assert_equal 14.0, status[:points_gained]
    end

    test "check_live_status detects stop loss exit when sl is breached" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 98.0 # +8 pts
      sl = 85.0     # -5 pts

      # Live LTP drops to 85.0 (<= 85.0 SL)
      status = service.check_live_status(85.0, target, sl)

      assert_equal "EXECUTE_EXIT_STOP_LOSS", status[:status]
      assert_equal 85.0, status[:current_value]
      assert_equal 5.0, status[:points_lost]
    end

    test "check_live_status holds position while within target and stop loss" do
      service = StrictScalperService.new(24200.0, 90.0, 85.0)
      target = 98.0
      sl = 85.0

      # Live LTP is 93.0 (between 85.0 and 98.0)
      status = service.check_live_status(93.0, target, sl)

      assert_equal "HOLD_POSITION", status[:status]
      assert_equal 93.0, status[:current_value]
    end

    test "automated directional trigger enters trade with 1 lot only and monitors profit exit on trailing target SL" do
      # Test directional single-leg trade (CALL only, never both)
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
      assert_not_nil trade
      assert trade.active?
      assert_equal 90.0, trade.combined_entry_price.to_f
      assert_equal 98.0, trade.take_profit_target.to_f # +8 pts
      assert_equal 85.0, trade.stop_loss_limit.to_f     # -5 pts
      assert_equal 65, trade.quantity, "Strictly 1 lot only"
      assert_not_nil trade.ce_instrument
      assert_nil trade.pe_instrument, "Must not trade Put when Call is traded"

      ce_pos = @account.positions.find_by(instrument: @ce)
      pe_pos = @account.positions.find_by(instrument: @pe)
      assert_not_nil ce_pos
      assert_nil pe_pos, "Put position must not be opened"
      assert ce_pos.open?

      # Target hit: CE rises to 98.0 (+8 pts). Does NOT exit immediately, locks SL at 90 + 5 = 95.0
      @ce.update!(last_price: 98.0)
      StrictScalperService.monitor_active_trade!(trade)
      assert trade.reload.active?, "Must stay active after reaching +8 pts target"
      assert_equal 95.0, trade.trailing_sl.to_f # entry + 5

      # Price drops to trailing target SL (95.0) -> exits with PROFIT_EXIT
      @ce.update!(last_price: 95.0)
      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert_equal "PROFIT_EXIT", trade.status
      assert trade.profit_exit?
      assert_equal 5.0, trade.points_pnl
      assert_equal 325.0, trade.realized_pnl # 5.0 * 65

      ce_pos.reload
      assert_equal 0, ce_pos.quantity
    end

    test "automated directional trigger monitors stop loss and exits immediately on -5% loss" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
      assert_not_nil trade
      assert trade.active?

      # Stop loss hit (CE drops to 85.0 <= 85.0 SL)
      @ce.update!(last_price: 85.0)

      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert_equal "STOP_LOSS_EXIT", trade.status
      assert trade.stop_loss_exit?
      assert_equal(-5.0, trade.points_pnl)
      assert_equal(-325.0, trade.realized_pnl) # -5.0 * 65
    end

    test "automated directional trigger enters PUT trade on bearish signal" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "put")
      assert_not_nil trade
      assert trade.active?
      assert_equal 85.0, trade.combined_entry_price.to_f
      assert_not_nil trade.pe_instrument
      assert_nil trade.ce_instrument, "Must not trade Call when Put is traded"
    end

    test "strike selection prevents low-priced strike conflict with SL" do
      # If CE has low price (e.g. 4.0), it should not be entered
      @ce.update!(last_price: 4.0)
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
      assert_nil trade, "Trade should be rejected when option premium is lower than MIN_OPTION_PREMIUM"
    end

    test "allows unlimited trades without daily cap restrictions" do
      start_of_day = Time.current.in_time_zone("Asia/Kolkata").beginning_of_day

      # Create 10 completed trades for today
      10.times do |i|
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

      assert_equal 10, StrictScalperService.today_trades_count(@account)
      assert_not StrictScalperService.daily_trade_limit_reached?(@account)
      assert_equal 999, StrictScalperService.daily_trades_remaining(@account)

      # 11th trade is permitted (no daily cap)
      eleventh_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
      assert_not_nil eleventh_trade, "11th trade of the day must be allowed as there are no restrictions on trades"
    end

    test "exits trade from 8 points profit target trailing SL" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
      assert_not_nil trade
      assert_equal 90.0, trade.combined_entry_price.to_f
      assert_equal 98.0, trade.take_profit_target.to_f # +8 pts Target
      assert_equal 85.0, trade.stop_loss_limit.to_f    # -5 pts SL

      # Price rises to 96.0 (+6 pts gain) - does not exit early, trailing SL rises to 91.0
      @ce.update!(last_price: 96.0)
      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert trade.active?, "Trade must remain active and hold until full 8 pts target is captured"
      assert_equal 91.0, trade.trailing_sl.to_f

      # Price reaches 98.0 (>= 98.0 target): locks in SL at 90 + 5 = 95.0
      @ce.update!(last_price: 98.0)
      StrictScalperService.monitor_active_trade!(trade)
      assert trade.reload.active?, "Must stay active after reaching target and trail SL"
      assert_equal 95.0, trade.trailing_sl.to_f

      # Pullback hits trailing target SL (95.0) -> exits with PROFIT_EXIT
      @ce.update!(last_price: 95.0)
      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert_equal "PROFIT_EXIT", trade.status, "Must exit from trailing SL with profit"
      assert trade.profit_exit?
      assert trade.points_pnl >= 5.0
    end

    test "ignores zero or glitched LTP ticks and does not fire fake stop loss exits" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
      assert_not_nil trade
      assert trade.active?

      # Simulate corrupted ₹0.0 tick from feed
      @ce.update!(last_price: 0.0)
      StrictScalperService.monitor_active_trade!(trade)

      trade.reload
      assert trade.active?, "Trade must stay ACTIVE when feed temporarily reports ₹0.0"
      assert_nil trade.exited_at
    end

    test "auto squares off all active trades outside 9:30 AM to 3:15 PM IST" do
      trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
      assert_not_nil trade
      assert trade.active?

      # Advance time to 3:16 PM IST (outside 9:30 AM - 3:15 PM window)
      travel_to Time.zone.parse("2026-10-19 15:16:00") do
        StrictScalperService.monitor_active_trade!(trade)

        trade.reload
        assert_equal "TIME_STOP_EXIT", trade.status, "Active trade must be squared off immediately with TIME_STOP_EXIT outside 9:30 AM - 3:15 PM"
        assert trade.time_stop_exit?
        assert_not_nil trade.exited_at

        # Ensure no new trades can be entered
        new_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil new_trade, "No new scalp trades should be triggered outside 9:30 AM - 3:15 PM window"
      end
    end

    test "strict day schedule enforces Nifty only on Mon Tue Fri and Sensex only on Wed Thu" do
      Instrument.find_or_create_by!(symbol: "SENSEX") do |i|
        i.name = "BSE SENSEX Index"
        i.instrument_type = "index"
        i.exchange = "BSE"
        i.last_price = 78420.0
        i.previous_close = 78350.0
        i.lot_size = 20
      end
      Instrument.find_or_create_by!(symbol: "SENSEX 78400 CE") do |i|
        i.name = "SENSEX 78400 CE"
        i.instrument_type = "option_ce"
        i.underlying_symbol = "SENSEX"
        i.strike_price = 78400.0
        i.exchange = "BSE"
        i.last_price = 120.0
        i.previous_close = 115.0
        i.lot_size = 20
      end

      # Monday, Tuesday, Friday -> NIFTY 50 ONLY (SENSEX blocked)
      ["2026-10-19 10:30:00", "2026-10-20 10:30:00", "2026-10-23 10:30:00"].each do |ts|
        travel_to Time.zone.parse(ts) do
          @account.scalper_trades.destroy_all
          nifty_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
          assert_not_nil nifty_trade, "NIFTY 50 must be allowed on #{ts}"
          nifty_trade.destroy!

          sensex_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "SENSEX")
          assert_nil sensex_trade, "SENSEX must be BLOCKED on #{ts} (Mon/Tue/Fri Nifty only)"
        end
      end

      # Wednesday, Thursday -> SENSEX ONLY (NIFTY 50 blocked)
      ["2026-10-21 10:30:00", "2026-10-22 10:30:00"].each do |ts|
        travel_to Time.zone.parse(ts) do
          @account.scalper_trades.destroy_all
          nifty_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
          assert_nil nifty_trade, "NIFTY 50 must be BLOCKED on #{ts} (Wed/Thu Sensex only)"

          sensex_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "SENSEX")
          assert_not_nil sensex_trade, "SENSEX must be allowed on #{ts}"
          sensex_trade.destroy!
        end
      end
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
      chosen_opt = trade.ce_instrument || trade.pe_instrument
      assert_not_nil chosen_opt
      assert_equal 22650.0, chosen_opt.strike_price
    end

    test "allows continuous trading at mid-day without morning or afternoon lockout" do
      # 12:00 PM on Monday -> NIFTY 50
      travel_to Time.zone.parse("2026-10-19 12:00:00") do
        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_not_nil trade, "Indices must be allowed to trade continuously through mid-day (12:00 PM) without split session locks"
        assert trade.active?
      end
    end

    test "enforces trading hours for indices" do
      # 10:00 AM Monday (Indices Open window: 9:30 AM - 3:15 PM IST)
      travel_to Time.zone.parse("2026-10-19 10:00:00") do
        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_not_nil trade
      end

      # 9:15 AM (Before 9:30 AM window)
      travel_to Time.zone.parse("2026-10-19 09:15:00") do
        @account.scalper_trades.destroy_all
        pre_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil pre_trade, "No trades allowed before 9:30 AM"
      end

      # 8:00 PM (Outside trading window)
      travel_to Time.zone.parse("2026-10-19 20:00:00") do
        @account.scalper_trades.destroy_all
        idx_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil idx_trade, "Indices should not trade in the evening"
      end

      # 4:00 PM (Outside trading window)
      travel_to Time.zone.parse("2026-10-19 16:00:00") do
        @account.scalper_trades.destroy_all
        idx_trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", enforce_trading_hours: true)
        assert_nil idx_trade, "No trades allowed after 3:15 PM"
      end
    end

    test "process_account honors WAIT signal when Nifty 50 breadth and filters conflict" do
      # Set spot below previous_close so VWAP is bearish while test ADX/breadth conflict -> WAIT
      @nifty.update!(last_price: 24100.0, previous_close: 24250.0)
      Rails.cache.clear

      StrictScalperService.process_account!(@account, underlying_symbol: "NIFTY 50")
      assert_equal 0, @account.scalper_trades.count, "Auto-pilot must WAIT instead of forcing trades when breadth & filters disagree"
    end

    test "process_account enforces longer cooldown after stop loss exit" do
      @account.scalper_trades.create!(
        underlying_symbol: "NIFTY 50",
        strike_price: 24200.0,
        status: "STOP_LOSS_EXIT",
        combined_entry_price: 90.0,
        take_profit_target: 100.0,
        stop_loss_limit: 85.0,
        ce_instrument: @ce,
        points_pnl: -5.0,
        realized_pnl: -325.0,
        quantity: 65,
        auto_pilot: true,
        entered_at: 2.minutes.ago,
        exited_at: 20.seconds.ago
      )

      StrictScalperService.process_account!(@account, underlying_symbol: "NIFTY 50")
      assert_equal 1, @account.scalper_trades.count, "Must wait > 45s after a Stop Loss exit instead of re-entering at 20s"
    end

    test "sensex uses 20 points target and 15 points sl while nifty keeps 10 points target and 5 points sl" do
      sensex = Instrument.find_or_create_by!(symbol: "SENSEX") do |i|
        i.name = "BSE SENSEX Index"
        i.instrument_type = "index"
        i.exchange = "BSE"
        i.last_price = 78420.0
        i.previous_close = 78350.0
        i.lot_size = 20
      end
      sensex_ce = Instrument.find_or_create_by!(symbol: "SENSEX 78400 CE") do |i|
        i.name = "SENSEX 78400 CE"
        i.instrument_type = "option_ce"
        i.underlying_symbol = "SENSEX"
        i.strike_price = 78400.0
        i.exchange = "BSE"
        i.last_price = 200.0
        i.previous_close = 195.0
        i.lot_size = 20
      end
      sensex.update!(last_price: 78420.0, lot_size: 20)
      sensex_ce.update!(last_price: 200.0, lot_size: 20)

      nifty_plan = StrictScalperService.new(24200.0, 90.0, 85.0, step: 50.0, underlying_symbol: "NIFTY 50").generate_trade_plan(direction: :call, entry_price: 90.0)
      assert_equal 8.0, nifty_plan[:target_points]
      assert_equal 5.0, nifty_plan[:sl_points]
      assert_equal 98.0, nifty_plan[:take_profit_target]
      assert_equal 85.0, nifty_plan[:stop_loss_limit]

      sensex_plan = StrictScalperService.new(78420.0, 200.0, 190.0, step: 100.0, underlying_symbol: "SENSEX").generate_trade_plan(direction: :call, entry_price: 200.0)
      assert_equal 20.0, sensex_plan[:target_points]
      assert_equal 15.0, sensex_plan[:sl_points]
      assert_equal 220.0, sensex_plan[:take_profit_target]
      assert_equal 185.0, sensex_plan[:stop_loss_limit]

      # Thursday (SENSEX scheduled day)
      travel_to Time.zone.parse("2026-10-22 10:30:00") do
        @account.scalper_trades.destroy_all

        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "SENSEX")
        assert_not_nil trade
        entry = trade.combined_entry_price.to_f
        chosen_opt = trade.ce_instrument || trade.pe_instrument
        assert_not_nil chosen_opt
        assert_equal (entry + 20.0).round(2), trade.take_profit_target.to_f
        assert_equal [(entry - 15.0).round(2), 0.50].max, trade.stop_loss_limit.to_f
        # Trailing SL starts at initial SL (entry - 15 pts)
        assert_equal trade.stop_loss_limit.to_f, trade.trailing_sl.to_f

        # +12 pts move must stay ACTIVE on SENSEX (target is +20, not +10)
        # Trailing SL should rise: peak = entry+12, trail_sl = entry+12-15 = entry-3
        chosen_opt.update!(last_price: (entry + 12.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?, "SENSEX must not exit at +12 pts when target is +20 pts"
        assert_equal (entry + 12.0).round(2), trade.highest_price.to_f
        assert_equal [(entry + 12.0 - 15.0).round(2), trade.stop_loss_limit.to_f].max.round(2), trade.trailing_sl.to_f

        # Pullback that stays ABOVE trailing SL (entry-3): LTP = entry - 1
        # (peak was entry+12, trail_sl = entry-3 → entry-1 is above trail SL, so HOLD)
        chosen_opt.update!(last_price: (entry - 1.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        assert trade.reload.active?, "SENSEX must not stop-out at LTP=entry-1 when trailing SL is at entry-3"

        # >= +20 pts move (+23 pts) exits with PROFIT_EXIT
        chosen_opt.update!(last_price: (entry + 23.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert_equal "PROFIT_EXIT", trade.status
        assert_equal 23.0, trade.points_pnl.to_f

        # Second trade: trailing SL exits when LTP drops far below the raised SL
        trade2 = StrictScalperService.trigger_entry!(@account, underlying_symbol: "SENSEX")
        assert_not_nil trade2
        entry2 = trade2.combined_entry_price.to_f
        chosen_opt2 = trade2.ce_instrument || trade2.pe_instrument
        # First raise peak to entry2+10 → trailing SL = entry2-5
        chosen_opt2.update!(last_price: (entry2 + 10.0).round(2))
        StrictScalperService.monitor_active_trade!(trade2)
        assert trade2.reload.active?
        # Now drop below trailing SL (entry2-5): LTP = entry2-6
        chosen_opt2.update!(last_price: (entry2 - 6.0).round(2))
        StrictScalperService.monitor_active_trade!(trade2)
        trade2.reload
        assert_equal "STOP_LOSS_EXIT", trade2.status
      end
    end

    test "nifty trailing sl rises with ltp and exits when ltp drops below trailing sl" do
      travel_to Time.zone.parse("2026-10-19 11:00:00") do
        @account.scalper_trades.destroy_all
        @ce.update!(last_price: 90.0)

        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50")
        assert_not_nil trade
        opt = trade.ce_instrument || trade.pe_instrument
        assert_not_nil opt
        entry = trade.combined_entry_price.to_f
        # Initial: highest_price=entry, trailing_sl=entry-5
        assert_equal entry, trade.highest_price.to_f
        assert_equal [(entry - 5.0).round(2), 0.50].max, trade.trailing_sl.to_f

        # LTP rises by 5 pts → trailing SL should rise to entry (entry+5 - 5)
        opt.update!(last_price: (entry + 5.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?
        assert_equal (entry + 5.0).round(2), trade.highest_price.to_f
        assert_equal entry, trade.trailing_sl.to_f   # (entry + 5) - 5

        # LTP rises by another 2 pts (entry + 7) → trailing SL rises to entry + 2
        opt.update!(last_price: (entry + 7.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?
        assert_equal (entry + 2.0).round(2), trade.trailing_sl.to_f   # (entry + 7) - 5

        # LTP drops back to entry + 3 → trailing SL stays at entry + 2 (never lowers)
        opt.update!(last_price: (entry + 3.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?, "Must stay active while LTP is above trailing SL"
        assert_equal (entry + 7.0).round(2), trade.highest_price.to_f  # peak unchanged
        assert_equal (entry + 2.0).round(2), trade.trailing_sl.to_f    # unchanged (does not lower)

        # LTP drops to entry + 2 (hits trailing SL) → STOP_LOSS_EXIT
        opt.update!(last_price: (entry + 2.0).round(2))
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert_equal "STOP_LOSS_EXIT", trade.status, "Must exit when LTP hits trailing SL"
      end
    end

    test "nifty target runner: does not exit at +8 pts target, raises SL to entry + 5, trails upward on higher LTP, and exits on SL" do
      travel_to Time.zone.parse("2026-10-19 11:30:00") do
        @account.scalper_trades.destroy_all
        @ce.update!(last_price: 102.0)
        @pe.update!(last_price: 102.0)

        trade = StrictScalperService.trigger_entry!(@account, underlying_symbol: "NIFTY 50", direction: "call")
        assert_not_nil trade
        opt = trade.ce_instrument || trade.pe_instrument
        assert_not_nil opt
        entry = trade.combined_entry_price.to_f # 102.0
        assert_equal 102.0, entry
        assert_equal 110.0, trade.take_profit_target.to_f # entry + 8 pts target
        assert_equal 97.0, trade.trailing_sl.to_f         # entry - 5 pts initial SL

        # 1. LTP increases to 110.0 (+8 pts target hit):
        # Does NOT exit at 110.0! SL increases by 5 pts to 102 + 5 = 107.0
        opt.update!(last_price: 110.0)
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?, "Must NOT exit when target 110 (+8 pts) is reached; must stay active and trail SL"
        assert_equal 110.0, trade.highest_price.to_f
        assert_equal 107.0, trade.trailing_sl.to_f # 102 + 5 = 107.0

        # 2. LTP increases to 111.0: SL increases to 108.0
        opt.update!(last_price: 111.0)
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?
        assert_equal 111.0, trade.highest_price.to_f
        assert_equal 108.0, trade.trailing_sl.to_f

        # 3. LTP increases to 115.0: SL increases to 112.0
        opt.update!(last_price: 115.0)
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?
        assert_equal 115.0, trade.highest_price.to_f
        assert_equal 112.0, trade.trailing_sl.to_f

        # 4. Pullback: LTP drops to 113.0: stays active, SL remains 112.0
        opt.update!(last_price: 113.0)
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert trade.active?
        assert_equal 112.0, trade.trailing_sl.to_f

        # 5. LTP drops to 112.0 (hits trailing SL):
        # Exits on the SL with locked profit (+10.0 pts)!
        opt.update!(last_price: 112.0)
        StrictScalperService.monitor_active_trade!(trade)
        trade.reload
        assert_equal "PROFIT_EXIT", trade.status, "Must exit with PROFIT_EXIT when trailing target SL is hit"
        assert_equal 10.0, trade.points_pnl.to_f
      end
    end
  end
end
