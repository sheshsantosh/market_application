# frozen_string_literal: true

module OptionsAlgo
  class StrictScalperService
    TARGET_ROOM = 10.0
    SL_ROOM     = 5.0
    MAX_DAILY_TRADES = 5 # Strict daily cap: maximum 5 trades per day across account
    MIN_OPTION_PREMIUM = 25.0 # Quality filter: prevents strike price < SL conflict

    attr_reader :spot, :ce_premium, :pe_premium, :step

    def initialize(current_spot_price, atm_call_premium, atm_put_premium = 0.0, step: 50.0)
      @spot = current_spot_price.to_f
      @ce_premium = atm_call_premium.to_f
      @pe_premium = atm_put_premium.to_f
      @step = step.to_f > 0 ? step.to_f : 50.0
    end

    # 1. Trade Generation Plan (With SL Conflict Guard)
    def generate_trade_plan
      atm_strike = (@spot / @step).round * @step
      combined_entry = (@ce_premium + @pe_premium).round(2)

      # Strict 10 points target and 5 points SL
      # Stop loss conflict guard: SL can never drop below 0.50, and entry must be > SL_ROOM
      target_premium = (combined_entry + TARGET_ROOM).round(2)
      sl_premium     = [(combined_entry - SL_ROOM).round(2), 0.50].max

      flow = InstitutionalFlowService.current_flow rescue nil

      {
        strategy: "Strict 1:2 Scalper (10 Target / 5 SL)",
        strike_price: atm_strike,
        combined_entry_price: combined_entry,
        take_profit_target: target_premium, # Entry + 10 pts
        stop_loss_limit: sl_premium,        # Entry - 5 pts
        institutional_sentiment: flow&.sentiment || "NEUTRAL",
        institutional_guidance: flow&.scalper_guidance || "1:2 Scalping active with +10 pts target & -5 pts stop loss.",
        execution_rules: [
          "Target: Strict +10 points profit exit",
          "Stop Loss: Strict -5 points protection exit",
          "Strike Filter: Minimum premium >= ₹25.0 to eliminate SL conflicts",
          "Trading Hours: 9:15 AM - 3:30 PM IST (Indices continuous)"
        ]
      }
    end

    # 2. Live Monitoring Loop (Tick Data Processor)
    # Strictly enforces 1:2 risk-reward (+10.0 target limit fill, -5.0 stop loss limit fill)
    def check_live_status(current_live_ce, current_live_pe, target, sl)
      current_combined = (current_live_ce.to_f + current_live_pe.to_f).round(2)

      if current_combined >= target
        {
          status: "EXECUTE_EXIT_PROFIT",
          points_gained: TARGET_ROOM,
          current_combined_value: current_combined
        }
      elsif current_combined <= sl
        {
          status: "EXECUTE_EXIT_STOP_LOSS",
          points_lost: SL_ROOM,
          current_combined_value: current_combined
        }
      else
        {
          status: "HOLD_POSITION",
          current_combined_value: current_combined
        }
      end
    end

    # =========================================================================
    # Automated Execution & Background Engine
    # =========================================================================

    class << self
      # Daily Trade Tracking (Strict 5 trades per day limit across Nifty, Sensex, Bank Nifty, and Gold)
      def today_trades_count(account)
        return 0 unless account

        start_of_day = Time.current.in_time_zone("Asia/Kolkata").beginning_of_day
        account.scalper_trades.where("created_at >= ?", start_of_day).count
      end

      def daily_trade_limit_reached?(account)
        today_trades_count(account) >= MAX_DAILY_TRADES
      end

      def daily_trades_remaining(account)
        [MAX_DAILY_TRADES - today_trades_count(account), 0].max
      end

      # Called automatically on every market tick (e.g. from MarketSimulationController#tick)
      def process_account!(account, underlying_symbol: "NIFTY 50", strategy_mode: nil)
        return unless account

        account.with_lock do
          active_trade = account.scalper_trades.active.last

          if active_trade
            monitor_active_trade!(active_trade)
          else
            latest_trade = account.scalper_trades.recent.first
            auto_pilot = latest_trade ? latest_trade.auto_pilot : true

            if auto_pilot
              # Check Daily 5-Trades Limit
              return if daily_trade_limit_reached?(account)

              # Enforce active market segment (Indices continuous 9:15 - 15:30 IST)
              return unless TradingHoursService.in_indices_trading_window?

              # Target underlying determination (strictly NIFTY 50 or SENSEX)
              target_underlying = underlying_symbol.to_s.upcase == "SENSEX" ? "SENSEX" : "NIFTY 50"

              target_strategy = strategy_mode.presence || latest_trade&.strategy_type || "strict_1_2"

              # Cooldown check: wait at least 8 seconds after previous exit before auto-entering next trade
              if latest_trade&.exited_at && (Time.current - latest_trade.exited_at) < 8.seconds
                return
              end

              trigger_entry!(account, underlying_symbol: target_underlying, strategy_mode: target_strategy, enforce_trading_hours: true)
            end
          end
        end
      end

      # Automatically monitors an open scalper trade against live market ticks
      def monitor_active_trade!(trade)
        if trade.gamma_outlier?
          monitor_gamma_outlier_trade!(trade)
        else
          monitor_strict_straddle_trade!(trade)
        end
      end

      # 1:2 Strict Straddle monitoring (+10 Target / -5 SL)
      def monitor_strict_straddle_trade!(trade)
        ce = trade.ce_instrument&.reload
        pe = trade.pe_instrument&.reload
        return unless ce && pe

        current_ce = ce.last_price.to_f
        current_pe = pe.last_price.to_f
        current_combined = (current_ce + current_pe).round(2)

        service = new(trade.strike_price, trade.ce_entry_price, trade.pe_entry_price)
        check = service.check_live_status(current_ce, current_pe, trade.take_profit_target, trade.stop_loss_limit)

        case check[:status]
        when "EXECUTE_EXIT_PROFIT"
          execute_exit!(trade, exit_type: "PROFIT_EXIT", points: TARGET_ROOM, reason: "Target +10 pts hit!")
        when "EXECUTE_EXIT_STOP_LOSS"
          execute_exit!(trade, exit_type: "STOP_LOSS_EXIT", points: -SL_ROOM, reason: "Stop Loss -5 pts hit!")
        else
          # HOLD_POSITION: update live metrics
          points = (current_combined - trade.combined_entry_price.to_f).round(2)
          trade.update_columns(
            current_combined_price: current_combined,
            points_pnl: points,
            updated_at: Time.current
          )

          if trade.execution_logs.blank? || trade.execution_logs.size < 2
            trade.append_log!("📊 Live Tick: CE ₹#{current_ce} + PE ₹#{current_pe} = ₹#{current_combined} (#{points >= 0 ? '+' : ''}#{points} pts)")
          end
        end
      end

      # 70% Gamma Outlier monitoring (+70% Target / -35% SL / 5-min Time Stop)
      def monitor_gamma_outlier_trade!(trade)
        opt = trade.ce_instrument&.reload || trade.pe_instrument&.reload
        return unless opt

        current_price = opt.last_price.to_f
        seconds_held = trade.seconds_in_trade
        service = GammaOutlierService.new(trade.underlying_symbol)
        check = service.check_live_status(trade.combined_entry_price, current_price, seconds_held)

        case check[:status]
        when "EXECUTE_EXIT_PROFIT_70"
          execute_exit!(trade, exit_type: "PROFIT_EXIT", points: check[:points_gained], reason: check[:exit_reason])
        when "EXECUTE_EXIT_STOP_LOSS"
          execute_exit!(trade, exit_type: "STOP_LOSS_EXIT", points: -check[:points_lost], reason: check[:exit_reason])
        when "EXECUTE_EXIT_TIME_STOP"
          execute_exit!(trade, exit_type: "TIME_STOP_EXIT", points: check[:points_diff], reason: check[:exit_reason])
        else
          points = (current_price - trade.combined_entry_price.to_f).round(2)
          trade.update_columns(
            current_combined_price: current_price,
            points_pnl: points,
            updated_at: Time.current
          )

          if trade.execution_logs.blank? || trade.execution_logs.size < 2
            trade.append_log!("🚀 Live 70% Gamma Tick: #{opt.symbol} @ ₹#{current_price} (#{points >= 0 ? '+' : ''}#{points} pts / #{trade.live_percentage_return}%) [Hold: #{seconds_held}s / #{GammaOutlierService::MAX_HOLD_SECONDS}s]")
          end
        end
      end

      # Triggers entry for a new scalper trade (Index Options Straddle or 70% Gamma Outlier)
      def trigger_entry!(account, underlying_symbol: "NIFTY 50", strategy_mode: "strict_1_2", enforce_trading_hours: false)
        # Ensure only 1 active scalper trade per account
        return if account.scalper_trades.active.exists?

        # Strict Daily 5-Trades Limit across account
        return if daily_trade_limit_reached?(account)

        # Strict Trading Window Check
        if enforce_trading_hours
          return unless TradingHoursService.in_indices_trading_window?
        end

        return nil if underlying_symbol.to_s.upcase.include?("BANKNIFTY")

        norm_symbol = underlying_symbol.to_s.upcase == "SENSEX" ? "SENSEX" : "NIFTY 50"

        if strategy_mode.to_s == "gamma_70_outlier"
          trigger_gamma_outlier_entry!(account, norm_symbol)
        else
          trigger_indices_options_entry!(account, norm_symbol)
        end
      end

      # Index Options (Nifty / Sensex) 10 Target / 5 SL Trade Entry
      def trigger_indices_options_entry!(account, underlying_symbol)
        return if daily_trade_limit_reached?(account)
        return nil if underlying_symbol.to_s.upcase.include?("BANKNIFTY")

        underlying = Instrument.find_by(symbol: underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
        return unless underlying

        step = underlying.symbol == "SENSEX" ? 100.0 : 50.0

        # Calculate EXACT live ATM strike directly matching chart spot price at this exact second
        exact_atm_strike = (underlying.last_price.to_f / step).round * step

        # Guarantee that option instruments exist and are synchronized for this exact strike
        MarketDataService.ensure_live_options_for_index!(underlying)

        ce = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: exact_atm_strike, instrument_type: "option_ce")
        pe = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: exact_atm_strike, instrument_type: "option_pe")

        # Fallback creation if options were not generated
        if ce.nil? || pe.nil?
          MarketDataService.generate_options_for_index!(underlying)
          ce = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: exact_atm_strike, instrument_type: "option_ce")
          pe = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: exact_atm_strike, instrument_type: "option_pe")
        end

        return unless ce && pe
        # Abort if premium is lower than MIN_OPTION_PREMIUM or SL to prevent conflict
        return if ce.last_price.to_f < MIN_OPTION_PREMIUM || pe.last_price.to_f < MIN_OPTION_PREMIUM

        service = new(underlying.last_price, ce.last_price, pe.last_price, step: step)
        plan = service.generate_trade_plan

        lot_size = underlying.lot_size.to_i > 0 ? underlying.lot_size.to_i : 65

        ce_exec_price = ce.last_price.to_f
        pe_exec_price = pe.last_price.to_f

        OrderExecutionService.execute_order!(
          account: account,
          instrument: ce,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "MIS",
          quantity: lot_size,
          price: ce_exec_price,
          execution_price: ce_exec_price
        )

        OrderExecutionService.execute_order!(
          account: account,
          instrument: pe,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "MIS",
          quantity: lot_size,
          price: pe_exec_price,
          execution_price: pe_exec_price
        )

        trade = account.scalper_trades.create!(
          underlying_symbol: underlying.symbol,
          strike_price: exact_atm_strike,
          status: "ACTIVE",
          combined_entry_price: plan[:combined_entry_price],
          take_profit_target: plan[:take_profit_target],
          stop_loss_limit: plan[:stop_loss_limit],
          current_combined_price: plan[:combined_entry_price],
          points_pnl: 0.0,
          ce_instrument: ce,
          pe_instrument: pe,
          ce_entry_price: ce_exec_price,
          pe_entry_price: pe_exec_price,
          quantity: lot_size,
          auto_pilot: true,
          entered_at: Time.current
        )

        trade_num = today_trades_count(account)
        now_ist = Time.current.in_time_zone("Asia/Kolkata").strftime("%H:%M:%S")

        # Multi-factor Pre-trade Analysis Collection (VIX, IV, Delta, Theta, OI/PCR, Volume, FII/DII, Zone)
        algo = MasterAlgoService.new(underlying.symbol).evaluate rescue nil
        zone = ZoneIndicatorService.current_analysis(underlying.symbol) rescue nil
        zone_str = zone ? "Zone #{zone[:signal]} (#{zone[:confidence]}%)" : "Zone NEUTRAL"

        trade.append_log!("⚡ Strike Calibrated: #{underlying.symbol} spot is ₹#{underlying.last_price} -> Executed ATM #{exact_atm_strike.to_i} at #{now_ist} IST")
        trade.append_log!("🤖 Auto-entered ATM #{exact_atm_strike.to_i} Straddle: #{ce.symbol} @ ₹#{ce_exec_price} + #{pe.symbol} @ ₹#{pe_exec_price} = ₹#{plan[:combined_entry_price]}")
        trade.append_log!("🎯 Target: ₹#{plan[:take_profit_target]} (+10 pts) | 🛑 Stop Loss: ₹#{plan[:stop_loss_limit]} (-5 pts) | Trade ##{trade_num} of #{MAX_DAILY_TRADES} today")

        if algo
          trade.append_log!("📊 Multi-Factor Audit: VIX #{algo.dig(:factors, :vix, :value)} | IV #{algo.dig(:factors, :greeks, :call_iv)}% | Delta #{algo.dig(:factors, :greeks, :call_delta)} | Theta #{algo.dig(:factors, :greeks, :call_theta)}/day | Vol #{algo.dig(:factors, :volume, :value)} | PCR #{algo.dig(:factors, :open_interest, :pcr)} | FII/DII #{algo.dig(:factors, :institutional, :sentiment)} | #{zone_str}")
        end

        trade
      end

      # 70% Gamma Outlier & Hero-or-Zero Entry Trigger (Directional Single-Leg OTM/ATM Option Buying)
      def trigger_gamma_outlier_entry!(account, underlying_symbol)
        return if daily_trade_limit_reached?(account)

        underlying = Instrument.find_by(symbol: underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
        return unless underlying

        MarketDataService.ensure_live_options_for_index!(underlying)

        gamma_service = GammaOutlierService.new(underlying.symbol)
        analysis = gamma_service.analyze
        rec = analysis[:recommended_strike]
        opt = rec[:instrument]

        if opt.nil?
          MarketDataService.generate_options_for_index!(underlying)
          opt = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: rec[:strike_price]) ||
                Instrument.where(underlying_symbol: underlying.symbol).first
        end

        return unless opt

        entry_price = [opt.last_price.to_f, 15.0].max.round(2)
        plan = gamma_service.generate_trade_plan(opt)
        return unless plan

        lot_size = underlying.lot_size.to_i > 0 ? underlying.lot_size.to_i : 65

        # Execute Market BUY for the high-gamma option contract
        OrderExecutionService.execute_order!(
          account: account,
          instrument: opt,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "MIS",
          quantity: lot_size,
          price: entry_price,
          execution_price: entry_price
        )

        trade = account.scalper_trades.create!(
          strategy_type: "gamma_70_outlier",
          underlying_symbol: underlying.symbol,
          strike_price: opt.strike_price,
          status: "ACTIVE",
          combined_entry_price: entry_price,
          take_profit_target: plan[:take_profit_target],
          stop_loss_limit: plan[:stop_loss_limit],
          current_combined_price: entry_price,
          points_pnl: 0.0,
          ce_instrument: opt.call_option? ? opt : nil,
          pe_instrument: opt.put_option? ? opt : nil,
          ce_entry_price: opt.call_option? ? entry_price : 0.0,
          pe_entry_price: opt.put_option? ? entry_price : 0.0,
          quantity: lot_size,
          auto_pilot: true,
          entered_at: Time.current
        )

        trade_num = today_trades_count(account)
        now_ist = Time.current.in_time_zone("Asia/Kolkata").strftime("%H:%M:%S")

        trade.append_log!("🚀 70% Gamma Outlier Trade ##{trade_num} Entered: #{opt.symbol} @ ₹#{entry_price} at #{now_ist} IST")
        trade.append_log!("🎯 Target +70%: ₹#{plan[:take_profit_target]} (+₹#{plan[:points_gain_target]}) | 🛑 Stop Loss -35%: ₹#{plan[:stop_loss_limit]} (-₹#{plan[:points_risk_limit]})")
        trade.append_log!("⏱️ 5-Minute Time Stop Active (300s): Auto-exit if breakout consolidates to eliminate Theta Decay / IV Crush trap.")
        trade.append_log!("📊 Risk Profile: 2:1 Positive Expectancy | SENSEX vs NIFTY Move: #{analysis.dig(:required_spot_move, :benchmark_move)}")

        trade
      end

      # Automatically squares off position and closes the scalper trade
      def execute_exit!(trade, exit_type:, points:, reason:)
        return unless trade.active?

        account = trade.account
        ce = trade.ce_instrument
        pe = trade.pe_instrument

        ce_exit = ce&.last_price.to_f
        pe_exit = pe&.last_price.to_f

        # In 1:2 Strict Scalper mode, strictly enforce +10.0 target limit or -5.0 stop loss
        if trade.strict_1_2?
          if exit_type == "PROFIT_EXIT"
            points = TARGET_ROOM
            combined_exit = trade.take_profit_target.to_f
            raw_sum = (ce_exit + pe_exit).to_f
            if raw_sum > 0
              ce_exit = ((ce_exit / raw_sum) * combined_exit).round(2)
              pe_exit = (combined_exit - ce_exit).round(2)
            else
              ce_exit = (combined_exit / 2.0).round(2)
              pe_exit = (combined_exit - ce_exit).round(2)
            end
          elsif exit_type == "STOP_LOSS_EXIT"
            points = -SL_ROOM
            combined_exit = trade.stop_loss_limit.to_f
            raw_sum = (ce_exit + pe_exit).to_f
            if raw_sum > 0
              ce_exit = ((ce_exit / raw_sum) * combined_exit).round(2)
              pe_exit = (combined_exit - ce_exit).round(2)
            else
              ce_exit = (combined_exit / 2.0).round(2)
              pe_exit = (combined_exit - ce_exit).round(2)
            end
          else
            combined_exit = if ce && pe
                              (ce_exit + pe_exit).round(2)
                            elsif ce
                              ce_exit
                            elsif pe
                              pe_exit
                            else
                              0.0
                            end
          end
        else
          # Gamma outlier mode
          if exit_type == "PROFIT_EXIT"
            combined_exit = trade.take_profit_target.to_f
            ce_exit = combined_exit if ce
            pe_exit = combined_exit if pe
          elsif exit_type == "STOP_LOSS_EXIT"
            combined_exit = trade.stop_loss_limit.to_f
            ce_exit = combined_exit if ce
            pe_exit = combined_exit if pe
          else
            combined_exit = if ce && pe
                              (ce_exit + pe_exit).round(2)
                            elsif ce
                              ce_exit
                            elsif pe
                              pe_exit
                            else
                              0.0
                            end
          end
        end

        total_realized = (points.to_f * trade.quantity).round(2)

        trade.update!(
          status: exit_type,
          exit_combined: combined_exit,
          points_pnl: points,
          realized_pnl: total_realized,
          ce_exit_price: ce_exit,
          pe_exit_price: pe_exit,
          exit_reason: reason,
          exited_at: Time.current
        )

        # Square off CE position if still open (long)
        if ce
          ce_pos = account.positions.find_by(instrument: ce)
          if ce_pos && ce_pos.long? && ce_pos.quantity > 0
            qty_to_close = [ce_pos.quantity, trade.quantity].min
            OrderExecutionService.execute_order!(
              account: account,
              instrument: ce,
              order_type: "MARKET",
              transaction_type: "SELL",
              product_type: "MIS",
              quantity: qty_to_close,
              price: ce_exit,
              execution_price: ce_exit
            )
          end
        end

        # Square off PE position if still open (long)
        if pe
          pe_pos = account.positions.find_by(instrument: pe)
          if pe_pos && pe_pos.long? && pe_pos.quantity > 0
            qty_to_close = [pe_pos.quantity, trade.quantity].min
            OrderExecutionService.execute_order!(
              account: account,
              instrument: pe,
              order_type: "MARKET",
              transaction_type: "SELL",
              product_type: "MIS",
              quantity: qty_to_close,
              price: pe_exit,
              execution_price: pe_exit
            )
          end
        end

        icon = case exit_type
               when "PROFIT_EXIT" then "🎯"
               when "TIME_STOP_EXIT" then "⏱️"
               else "🛑"
               end
        trade.append_log!("#{icon} #{reason} Exit at ₹#{combined_exit}: #{points >= 0 ? '+' : ''}#{points} pts (#{points >= 0 ? '+' : ''}₹#{total_realized})")
        trade
      end

      # Manual square off if requested
      def square_off_scalper!(account)
        active_trade = account.scalper_trades.active.last
        return unless active_trade

        ce = active_trade.ce_instrument
        pe = active_trade.pe_instrument
        current_combined = (ce&.last_price.to_f + pe&.last_price.to_f).round(2)
        points = (current_combined - active_trade.combined_entry_price.to_f).round(2)
        execute_exit!(active_trade, exit_type: "CANCELLED", points: points, reason: "Manual User Square Off")
      end

      # Toggle auto-pilot
      def toggle_auto_pilot!(account, enabled: nil)
        latest_trade = account.scalper_trades.recent.first
        current_state = latest_trade ? latest_trade.auto_pilot : true
        new_state = enabled.nil? ? !current_state : enabled

        if latest_trade
          latest_trade.update!(auto_pilot: new_state)
        end

        account.scalper_trades.active.update_all(auto_pilot: new_state)
        new_state
      end
    end
  end
end
