# frozen_string_literal: true

module OptionsAlgo
  class StrictScalperService
    TARGET_ROOM = 10.0
    SL_ROOM     = 5.0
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
          "Indices Hours: 9:30 AM - 11:30 AM & 1:00 PM - 3:30 PM IST",
          "Gold MCX Hours: 6:00 PM - 10:00 PM IST"
        ]
      }
    end

    # 2. Live Monitoring Loop (Tick Data Processor)
    def check_live_status(current_live_ce, current_live_pe, target, sl)
      current_combined = (current_live_ce.to_f + current_live_pe.to_f).round(2)

      if current_combined >= target
        {
          status: "EXECUTE_EXIT_PROFIT",
          points_gained: (current_combined - (target - TARGET_ROOM)).round(2)
        }
      elsif current_combined <= sl
        {
          status: "EXECUTE_EXIT_STOP_LOSS",
          points_lost: ((sl + SL_ROOM) - current_combined).round(2)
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
      # Called automatically on every market tick (e.g. from MarketSimulationController#tick)
      def process_account!(account, underlying_symbol: "NIFTY 50")
        return unless account

        account.with_lock do
          active_trade = account.scalper_trades.active.last

          if active_trade
            monitor_active_trade!(active_trade)
          else
            latest_trade = account.scalper_trades.recent.first
            auto_pilot = latest_trade ? latest_trade.auto_pilot : true

            if auto_pilot
              # Enforce strict market trading time windows:
              # - Indices (Nifty, Sensex, Bank Nifty): 9:30 - 11:30 AM & 1:00 - 3:30 PM IST
              # - Gold MCX: 6:00 PM - 10:00 PM IST
              # - All other times: TRADING STRICTLY PAUSED
              active_segment = TradingHoursService.active_market_segment
              return if active_segment == :closed

              # Target underlying determination based on active session:
              target_underlying = if active_segment == :gold
                                    "GOLD"
                                  else
                                    # Active segment is :indices
                                    sym = underlying_symbol.to_s.upcase
                                    if sym.include?("GOLD") || sym.include?("MCX")
                                      "NIFTY 50" # Gold cannot trade during indices daytime hours
                                    elsif sym.include?("SENSEX")
                                      "SENSEX"
                                    elsif sym.include?("BANKNIFTY")
                                      "BANKNIFTY"
                                    else
                                      "NIFTY 50"
                                    end
                                  end

              # Cooldown check: wait at least 8 seconds after previous exit before auto-entering next trade
              if latest_trade&.exited_at && (Time.current - latest_trade.exited_at) < 8.seconds
                return
              end

              trigger_entry!(account, underlying_symbol: target_underlying, enforce_trading_hours: true)
            end
          end
        end
      end

      # Automatically monitors an open scalper trade against live market ticks
      def monitor_active_trade!(trade)
        if trade.underlying_symbol == "GOLD" || trade.pe_instrument.nil?
          # Monitor Gold Commodity Trade (Single Instrument)
          gold = trade.ce_instrument&.reload
          return unless gold

          current_price = gold.last_price.to_f
          points = (current_price - trade.combined_entry_price.to_f).round(2)

          if current_price >= trade.take_profit_target
            execute_exit!(trade, exit_type: "PROFIT_EXIT", points: 10.0, reason: "Target +10 pts hit on Gold!")
          elsif current_price <= trade.stop_loss_limit
            execute_exit!(trade, exit_type: "STOP_LOSS_EXIT", points: -5.0, reason: "Stop Loss -5 pts hit on Gold!")
          else
            trade.update_columns(
              current_combined_price: current_price,
              points_pnl: points,
              updated_at: Time.current
            )

            if trade.execution_logs.blank? || trade.execution_logs.size < 2
              trade.append_log!("📊 Live Tick: GOLD LTP ₹#{current_price} (#{points >= 0 ? '+' : ''}#{points} pts)")
            end
          end
        else
          # Monitor Straddle Options Trade (CE + PE)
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
            execute_exit!(trade, exit_type: "PROFIT_EXIT", points: check[:points_gained], reason: "Target +10 pts hit!")
          when "EXECUTE_EXIT_STOP_LOSS"
            execute_exit!(trade, exit_type: "STOP_LOSS_EXIT", points: -check[:points_lost], reason: "Stop Loss -5 pts hit!")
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
      end

      # Triggers entry for a new scalper trade (Gold MCX or Index Options Straddle)
      def trigger_entry!(account, underlying_symbol: "NIFTY 50", enforce_trading_hours: false)
        # Ensure only 1 active scalper trade per account
        return if account.scalper_trades.active.exists?

        # Strict Trading Window Check
        if enforce_trading_hours
          if underlying_symbol.to_s.upcase.include?("GOLD")
            return unless TradingHoursService.in_gold_trading_window?
          else
            return unless TradingHoursService.in_indices_trading_window?
          end
        end

        if underlying_symbol.to_s.upcase.include?("GOLD")
          trigger_gold_entry!(account)
        else
          trigger_indices_options_entry!(account, underlying_symbol)
        end
      end

      # Gold MCX 10 Target / 5 SL Trade Entry
      def trigger_gold_entry!(account)
        gold = Instrument.find_by(symbol: "GOLD") || Instrument.find_by(symbol: "GOLDM")
        return unless gold

        entry_price = gold.last_price.to_f
        return if entry_price <= 0

        target = (entry_price + TARGET_ROOM).round(2)
        stop_loss = (entry_price - SL_ROOM).round(2)
        lot_size = gold.lot_size.to_i > 0 ? gold.lot_size.to_i : 1

        # Execute BUY order for Gold MCX
        OrderExecutionService.execute_order!(
          account: account,
          instrument: gold,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "MIS",
          quantity: lot_size,
          price: entry_price,
          execution_price: entry_price
        )

        trade = account.scalper_trades.create!(
          underlying_symbol: "GOLD",
          strike_price: entry_price,
          status: "ACTIVE",
          combined_entry_price: entry_price,
          take_profit_target: target,
          stop_loss_limit: stop_loss,
          current_combined_price: entry_price,
          points_pnl: 0.0,
          ce_instrument: gold,
          pe_instrument: nil,
          ce_entry_price: entry_price,
          pe_entry_price: 0.0,
          quantity: lot_size,
          auto_pilot: true,
          entered_at: Time.current
        )

        trade.append_log!("🤖 Auto-entered GOLD MCX Evening Scalp: LTP ₹#{entry_price} | Lot: #{lot_size}")
        trade.append_log!("🎯 Target: ₹#{target} (+10 pts) | 🛑 Stop Loss: ₹#{stop_loss} (-5 pts)")
        trade
      end

      # Index Options (Nifty / Bank Nifty / Sensex) 10 Target / 5 SL Trade Entry
      def trigger_indices_options_entry!(account, underlying_symbol)
        underlying = Instrument.find_by(symbol: underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
        return unless underlying

        step = case underlying.symbol
               when "NIFTY 50" then 50.0
               when "BANKNIFTY" then 100.0
               when "SENSEX" then 100.0
               else 50.0
               end

        ideal_strike = (underlying.last_price.to_f / step).round * step

        # Find closest available ATM/ITM option instruments
        available_strikes = Instrument.where(underlying_symbol: underlying.symbol).pluck(:strike_price).uniq.compact
        strike = available_strikes.min_by { |s| (s - ideal_strike).abs } || ideal_strike

        ce = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: strike, instrument_type: "option_ce")
        pe = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: strike, instrument_type: "option_pe")

        # Quality Filter / SL Conflict Resolution:
        # If CE or PE premium is below ₹25.0, a 5-point SL is too tight or impossible.
        # Find strikes where both legs have healthy premiums (>= ₹25.0).
        if ce.nil? || pe.nil? || ce.last_price.to_f < MIN_OPTION_PREMIUM || pe.last_price.to_f < MIN_OPTION_PREMIUM
          healthy_strikes = available_strikes.select do |s|
            c_opt = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: s, instrument_type: "option_ce")
            p_opt = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: s, instrument_type: "option_pe")
            c_opt && p_opt && c_opt.last_price.to_f >= MIN_OPTION_PREMIUM && p_opt.last_price.to_f >= MIN_OPTION_PREMIUM
          end

          if healthy_strikes.any?
            strike = healthy_strikes.min_by { |s| (s - ideal_strike).abs }
            ce = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: strike, instrument_type: "option_ce")
            pe = Instrument.find_by(underlying_symbol: underlying.symbol, strike_price: strike, instrument_type: "option_pe")
          end
        end

        return unless ce && pe
        # Abort if premium is lower than SL to prevent conflict
        return if ce.last_price.to_f <= SL_ROOM || pe.last_price.to_f <= SL_ROOM

        service = new(underlying.last_price, ce.last_price, pe.last_price, step: step)
        plan = service.generate_trade_plan

        lot_size = underlying.lot_size.to_i > 0 ? underlying.lot_size.to_i : 25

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
          strike_price: strike,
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

        trade.append_log!("🤖 Auto-entered ATM #{strike.to_i} Straddle: #{ce.symbol} @ ₹#{ce_exec_price} + #{pe.symbol} @ ₹#{pe_exec_price}. Combined: ₹#{plan[:combined_entry_price]}")
        trade.append_log!("🎯 Target: ₹#{plan[:take_profit_target]} (+10 pts) | 🛑 Stop Loss: ₹#{plan[:stop_loss_limit]} (-5 pts)")

        flow = InstitutionalFlowService.current_flow rescue nil
        if flow
          trade.append_log!("🐋 Big Investors Flow: #{flow.sentiment} | FII: #{flow.formatted_fii_net} | DII: #{flow.formatted_dii_net} | PCR: #{flow.pcr_ratio}")
        end

        trade
      end

      # Automatically squares off position and closes the scalper trade
      def execute_exit!(trade, exit_type:, points:, reason:)
        return unless trade.active?

        account = trade.account
        ce = trade.ce_instrument
        pe = trade.pe_instrument

        if trade.underlying_symbol == "GOLD" || pe.nil?
          # Exit Gold trade
          gold_exit = ce&.last_price.to_f
          total_realized = (points.to_f * trade.quantity).round(2)

          trade.update!(
            status: exit_type,
            exit_combined: gold_exit,
            points_pnl: points,
            realized_pnl: total_realized,
            ce_exit_price: gold_exit,
            pe_exit_price: 0.0,
            exit_reason: reason,
            exited_at: Time.current
          )

          if ce
            gold_pos = account.positions.find_by(instrument: ce)
            if gold_pos && gold_pos.open?
              qty_to_close = [gold_pos.quantity.abs, trade.quantity].min
              opp_side = gold_pos.long? ? "SELL" : "BUY"
              OrderExecutionService.execute_order!(
                account: account,
                instrument: ce,
                order_type: "MARKET",
                transaction_type: opp_side,
                product_type: "MIS",
                quantity: qty_to_close,
                price: gold_exit,
                execution_price: gold_exit
              )
            end
          end

          icon = exit_type == "PROFIT_EXIT" ? "🎯" : "🛑"
          trade.append_log!("#{icon} #{reason} Gold Exit at ₹#{gold_exit}: #{points >= 0 ? '+' : ''}#{points} pts (#{points >= 0 ? '+' : ''}₹#{total_realized})")
          trade
        else
          # Exit Straddle Options trade
          ce_exit = ce&.last_price.to_f
          pe_exit = pe&.last_price.to_f
          combined_exit = (ce_exit + pe_exit).round(2)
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

          icon = exit_type == "PROFIT_EXIT" ? "🎯" : "🛑"
          trade.append_log!("#{icon} #{reason} Combined at ₹#{combined_exit}. Auto-exit: #{points >= 0 ? '+' : ''}#{points} pts (#{points >= 0 ? '+' : ''}₹#{total_realized})")
          trade
        end
      end

      # Manual square off if requested
      def square_off_scalper!(account)
        active_trade = account.scalper_trades.active.last
        return unless active_trade

        if active_trade.underlying_symbol == "GOLD" || active_trade.pe_instrument.nil?
          gold = active_trade.ce_instrument
          current_price = gold&.last_price.to_f
          points = (current_price - active_trade.combined_entry_price.to_f).round(2)
          execute_exit!(active_trade, exit_type: "CANCELLED", points: points, reason: "Manual User Square Off on Gold")
        else
          ce = active_trade.ce_instrument
          pe = active_trade.pe_instrument
          current_combined = (ce&.last_price.to_f + pe&.last_price.to_f).round(2)
          points = (current_combined - active_trade.combined_entry_price.to_f).round(2)
          execute_exit!(active_trade, exit_type: "CANCELLED", points: points, reason: "Manual User Square Off")
        end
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
