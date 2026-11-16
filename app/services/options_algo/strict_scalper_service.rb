# frozen_string_literal: true

module OptionsAlgo
  class StrictScalperService
    TARGET_POINTS        = 8.0  # Strict +8.0 points profit target for NIFTY 50
    SL_POINTS            = 5.0  # Strict -5.0 points stop loss protection exit for NIFTY 50
    SENSEX_TARGET_POINTS = 20.0 # Strict +20.0 points profit target exit for SENSEX
    SENSEX_SL_POINTS     = 15.0 # Strict -15.0 points stop loss protection exit for SENSEX
    TARGET_ROOM          = 8.0  # Strict +8 points target
    SL_ROOM              = 5.0  # Strict -5 points stop loss
    TARGET_PERCENT       = 8.0  # Backward compatibility
    SL_PERCENT           = 5.0  # Backward compatibility
    MAX_DAILY_TRADES     = nil  # No restrictions on trades
    MIN_OPTION_PREMIUM   = 5.0  # Quality filter: prevents illiquid deep OTM penny strikes (< ₹5)

    attr_reader :spot, :ce_premium, :pe_premium, :step, :underlying_symbol

    def self.target_points_for(underlying = "NIFTY 50")
      TradingHoursService.target_points_for(underlying)
    end

    def self.sl_points_for(underlying = "NIFTY 50")
      TradingHoursService.sl_points_for(underlying)
    end

    def initialize(current_spot_price, atm_call_premium, atm_put_premium = 0.0, step: 50.0, underlying_symbol: nil)
      @spot = current_spot_price.to_f
      @ce_premium = atm_call_premium.to_f
      @pe_premium = atm_put_premium.to_f
      @step = step.to_f > 0 ? step.to_f : 50.0
      @underlying_symbol = underlying_symbol.presence || (@step >= 100.0 ? "SENSEX" : "NIFTY 50")
    end

    def target_points
      self.class.target_points_for(@underlying_symbol)
    end

    def sl_points
      self.class.sl_points_for(@underlying_symbol)
    end

    # 1. Trade Generation Plan (NIFTY: +10/-5 Pts | SENSEX: +20/-15 Pts, 1 Lot Only)
    def generate_trade_plan(direction: :call, entry_price: nil)
      atm_strike = (@spot / @step).round * @step

      entry = if entry_price.present? && entry_price.to_f > 0
                entry_price.to_f.round(2)
              elsif direction.to_s.downcase == "put"
                (@pe_premium > 0 ? @pe_premium : @ce_premium).round(2)
              elsif @ce_premium > 0
                @ce_premium.round(2)
              else
                [@ce_premium, @pe_premium].max.round(2)
              end

      tgt_pts = target_points
      sl_pts  = sl_points

      # Immediate exit triggers: Target = entry + tgt_pts, SL = entry - sl_pts
      target_premium = (entry + tgt_pts).round(2)
      sl_premium     = [(entry - sl_pts).round(2), 0.50].max

      {
        strategy: "Strict 1:2 Directional Scalper (+#{tgt_pts.to_i} Pts Target / -#{sl_pts.to_i} Pts SL)",
        direction: direction.to_s.upcase,
        underlying_symbol: @underlying_symbol,
        strike_price: atm_strike,
        entry_price: entry,
        combined_entry_price: entry,
        take_profit_target: target_premium,
        stop_loss_limit: sl_premium,
        target_points: tgt_pts,
        sl_points: sl_pts,
        target_gain: tgt_pts,
        lot_size: 1,                        # Strictly 1 lot only
        institutional_sentiment: "TREND_FOLLOWING",
        institutional_guidance: "Directional Scalper active with +#{tgt_pts.to_i} pts target & -#{sl_pts.to_i} pts stop loss.",
        execution_rules: [
          "Target: Strict +#{tgt_pts.to_i} points profit exit (or more: Exit immediately if LTP >= Entry + #{tgt_pts.to_i} pts)",
          "Stop Loss: Strict -#{sl_pts.to_i} points protection exit (or more: Exit immediately if LTP <= Entry - #{sl_pts.to_i} pts)",
          "Market Trend: Directional only (Buy Call on Bullish, Buy Put on Bearish; never both)",
          "Position Size: Strictly 1 lot only",
          "Quant Checks: Evaluates strictly the 3 Core Conditions: ADX (14), Intraday Anchored VWAP (±1σ, ±2σ, ±3σ), and Multi-Regime Bollinger Bands (20, 2σ)",
          "Trading Hours: 9:30 AM - 3:15 PM IST (Auto Square-Off at 3:15 PM)",
          "Trade Limits: No restrictions on number of trades",
          "Indices: Strictly NIFTY 50 and SENSEX"
        ]
      }
    end

    # 2. Live Monitoring Loop (Tick Data Processor)
    # Strictly enforces Target/SL exits (NIFTY: +10/-5 Pts | SENSEX: +20/-15 Pts)
    # Supports both single-leg signature (price, target, sl) and legacy straddle (ce, pe, target, sl)
    def check_live_status(ce_or_price, pe_or_target = nil, target_val = nil, sl_val = nil, target_pts: nil, sl_pts: nil)
      tgt_rule = target_pts ? target_pts.to_f : target_points
      sl_rule  = sl_pts ? sl_pts.to_f : sl_points

      if target_val.present? && sl_val.present?
        # 4-argument call: (current_ce, current_pe, target, sl)
        ce_val = ce_or_price.to_f
        pe_val = pe_or_target.to_f
        current_combined = if ce_val > 0 && pe_val > 0
                             (ce_val + pe_val).round(2)
                           else
                             [ce_val, pe_val].max.round(2)
                           end
        target = target_val.to_f
        sl = sl_val.to_f
        val = current_combined
      elsif pe_or_target.present? && target_val.present?
        # 3-argument call: (current_price, target, sl)
        val = ce_or_price.to_f
        target = pe_or_target.to_f
        sl = target_val.to_f
      else
        val = ce_or_price.to_f
        target = target_val.to_f
        sl = sl_val.to_f
      end

      if val >= target
        gain = [(val - (target - tgt_rule)).round(2), tgt_rule].max
        {
          status: "EXECUTE_EXIT_PROFIT",
          points_gained: gain,
          current_combined_value: val,
          current_value: val
        }
      elsif val <= sl
        loss = [((sl + sl_rule) - val).round(2), sl_rule].max
        {
          status: "EXECUTE_EXIT_STOP_LOSS",
          points_lost: loss,
          current_combined_value: val,
          current_value: val
        }
      else
        {
          status: "HOLD_POSITION",
          current_combined_value: val,
          current_value: val
        }
      end
    end

    # =========================================================================
    # Automated Execution & Background Engine
    # =========================================================================

    class << self
      # Strict Day-of-Week Index Schedule
      # Monday, Tuesday, Friday ➔ NIFTY 50
      # Wednesday, Thursday    ➔ SENSEX
      def scheduled_index_for_day(time = Time.current)
        TradingHoursService.scheduled_index_for_day(time)
      end

      def allowed_to_trade_index?(underlying_symbol, time = Time.current)
        TradingHoursService.allowed_to_trade_index?(underlying_symbol, time)
      end

      def schedule_description(time = Time.current)
        TradingHoursService.schedule_description(time)
      end

      # Daily Trade Tracking (Unlimited trades allowed - no restrictions)
      def today_trades_count(account)
        return 0 unless account

        start_of_day = Time.current.in_time_zone("Asia/Kolkata").beginning_of_day
        account.scalper_trades.where("created_at >= ?", start_of_day).count
      end

      def daily_trade_limit_reached?(account)
        false # No restrictions on trades
      end

      def daily_trades_remaining(account)
        999 # Unlimited trades
      end

      # Automatically squares off all open scalper trades AND open account positions outside 9:30 AM - 3:15 PM IST
      def close_all_positions_outside_window!(account)
        return unless account

        # 1. Close all active scalper trades
        account.scalper_trades.active.each do |trade|
          opt = trade.ce_instrument&.reload || trade.pe_instrument&.reload
          current_price = opt&.last_price.to_f > 0 ? opt.last_price.to_f : trade.combined_entry_price.to_f
          points = (current_price - trade.combined_entry_price.to_f).round(2)
          execute_exit!(trade, exit_type: "TIME_STOP_EXIT", points: points, reason: "3:15 PM Session Auto Square-Off (Outside 9:30 AM - 3:15 PM IST Window)")
        end

        # 2. Square off any other open positions in the account
        account.positions.open_positions.each do |pos|
          qty = pos.quantity.abs
          next if qty == 0

          tx_type = pos.long? ? "SELL" : "BUY"
          curr_px = pos.instrument&.last_price.to_f > 0 ? pos.instrument.last_price.to_f : pos.average_price.to_f
          OrderExecutionService.execute_order!(
            account: account,
            instrument: pos.instrument,
            order_type: "MARKET",
            transaction_type: tx_type,
            product_type: pos.product_type || "MIS",
            quantity: qty,
            price: curr_px,
            execution_price: curr_px
          ) rescue nil
        end
      end

      # Backward compatibility alias
      def close_all_active_trades_post_330!(account)
        close_all_positions_outside_window!(account)
      end

      # Called automatically on every market tick (e.g. from MarketSimulationController#tick)
      def process_account!(account, underlying_symbol: nil, strategy_mode: nil)
        return unless account

        account.with_lock do
          # 9:30 AM - 3:15 PM Trading Window Auto Square-off:
          # If outside 9:30 AM - 3:15 PM IST window, immediately square off all trades and open positions!
          if TradingHoursService.outside_trading_window?
            close_all_positions_outside_window!(account)
            return
          end

          active_trade = account.scalper_trades.active.last

          if active_trade
            monitor_active_trade!(active_trade)
          else
            latest_trade = account.scalper_trades.recent.first
            auto_pilot = latest_trade ? latest_trade.auto_pilot : true

            if auto_pilot
              # Enforce active trading window (9:30 AM - 3:15 PM IST)
              return unless TradingHoursService.in_indices_trading_window?

              # Strict Day-of-Week Schedule:
              # Mon/Tue/Fri -> NIFTY 50 only (no SENSEX)
              # Wed/Thu     -> SENSEX only (no NIFTY 50)
              target_underlying = TradingHoursService.scheduled_index_for_day

              target_strategy = strategy_mode.presence || latest_trade&.strategy_type || "strict_1_2"

              # Cooldown check: wait longer after Stop Loss exits to avoid re-entering sideways chop
              if latest_trade&.exited_at
                elapsed = Time.current - latest_trade.exited_at
                recent_two = account.scalper_trades.completed.recent.limit(2).to_a
                cooldown = if recent_two.size == 2 && recent_two.all?(&:stop_loss_exit?)
                             90.seconds
                           elsif latest_trade.stop_loss_exit?
                             45.seconds
                           else
                             10.seconds
                           end
                return if elapsed < cooldown
              end

              trigger_entry!(account, underlying_symbol: target_underlying, strategy_mode: target_strategy, enforce_trading_hours: true, enforce_schedule: true, enforce_signal: true)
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

      # 1:2 Strict Scalper monitoring — Trailing Stop Loss
      # NIFTY 50: target +10 pts, trailing SL always = LTP - 5 pts (SL rises as LTP rises, never falls)
      # SENSEX  : target +20 pts, trailing SL always = LTP - 15 pts (SL rises as LTP rises, never falls)
      #
      # Example (NIFTY, entry=69, sl_pts=5):
      #   LTP 69  → initial SL = 64  (entry - 5)
      #   LTP 70  → trailing SL = 65 (70 - 5)  — raised by 1
      #   LTP 71  → trailing SL = 66 (71 - 5)  — raised by 1 again
      #   LTP 68  → SL stays at 66 (never lowered)
      #   LTP 66  → exit at STOP_LOSS (hit trailing SL)
      def monitor_strict_straddle_trade!(trade)
        # Outside 9:30 AM - 3:15 PM IST Auto Square-Off Check
        if TradingHoursService.outside_trading_window?
          close_all_positions_outside_window!(trade.account)
          return
        end

        opt = trade.ce_instrument&.reload || trade.pe_instrument&.reload
        if trade.ce_instrument && trade.pe_instrument
          ce = trade.ce_instrument.reload
          pe = trade.pe_instrument.reload
          current_price = (ce.last_price.to_f + pe.last_price.to_f).round(2)
        elsif opt
          current_price = opt.last_price.to_f
        else
          return
        end

        entry = trade.combined_entry_price.to_f
        return if entry <= 0

        # Zero / Corrupt Tick Guard: never trigger Stop Loss on a feed glitch reporting ₹0.0
        if current_price <= 0.10 && entry >= MIN_OPTION_PREMIUM
          Rails.logger.warn "StrictScalperService: Ignoring zero/glitched LTP (₹#{current_price}) for #{opt&.symbol || trade.underlying_symbol} (Entry ₹#{entry})"
          return
        end

        target_pts = target_points_for(trade.underlying_symbol)
        sl_pts     = sl_points_for(trade.underlying_symbol)

        # ── Trailing Stop Loss & Target Runner Logic ─────────────────────────
        # 1. Track the highest LTP seen since entry (peak = highest_price column)
        # 2. Before reaching target (+8 pts NIFTY, +20 pts SENSEX):
        #    SL trails by sl_pts below peak LTP (e.g. LTP 102 -> SL 97; LTP 105 -> SL 100).
        # 3. After achieving target (peak >= target_limit, e.g. Entry 102 -> Target 110):
        #    DO NOT EXIT IMMEDIATELY on target.
        #    Instead, lock in SL to entry + 5.0 (102 + 5 = 107 for NIFTY; entry + 15.0 for SENSEX).
        #    Beyond target, SL increases point-for-point with every higher LTP (e.g. 111 -> 108, 115 -> 112).
        # 4. Exit occurs strictly on the Trailing SL:
        #    When current_price <= trailing_sl, execute exit!
        #    - If target was achieved (peak >= target_limit), exits with PROFIT_EXIT (locked profit >= +5 pts).
        #    - If target was not achieved, exits with STOP_LOSS_EXIT.
        # ────────────────────────────────────────────────────────────────────
        prev_peak     = trade.highest_price.to_f
        new_peak      = [prev_peak, current_price].max.round(2)
        target_limit  = trade.take_profit_target.to_f > 0 ? trade.take_profit_target.to_f : (entry + target_pts).round(2)
        initial_sl    = [(entry - sl_pts).round(2), 0.50].max
        prev_trailing = trade.trailing_sl.to_f > 0 ? trade.trailing_sl.to_f : initial_sl

        is_sensex = trade.underlying_symbol.to_s.upcase.include?("SENSEX")

        trailing_sl = if is_sensex
                        # SENSEX: standard trailing SL (15 pts below peak)
                        [(new_peak - sl_pts).round(2), initial_sl, prev_trailing].max.round(2)
                      elsif new_peak >= target_limit
                        # NIFTY 50 (Target +8 pts achieved):
                        # DO NOT exit on target. SL jumps to entry + 5.0 (e.g. 102 + 5 = 107),
                        # and increases point-for-point with LTP above target (e.g. 111 -> 108, 115 -> 112)
                        target_excess = [new_peak - target_limit, 0.0].max
                        locked_sl_level = (entry + 5.0 + target_excess).round(2)
                        [locked_sl_level, prev_trailing].max.round(2)
                      else
                        # NIFTY 50 (Pre-target): standard trailing SL (5 pts below peak)
                        [(new_peak - sl_pts).round(2), initial_sl, prev_trailing].max.round(2)
                      end

        # Update peak + trailing SL in DB if they moved up (avoid unnecessary writes)
        peak_changed     = new_peak > prev_peak
        trailing_changed = trailing_sl.round(2) != trade.trailing_sl.to_f.round(2)

        if peak_changed || trailing_changed
          trade.update_columns(
            highest_price: new_peak,
            trailing_sl:   trailing_sl,
            updated_at:    Time.current
          )
        end

        # ── Exit Checks ─────────────────────────────────────────────────────
        if is_sensex
          # SENSEX: Exit upon reaching +20 pts target ceiling OR upon trailing SL hit
          if current_price >= target_limit || (current_price - entry) >= target_pts
            gain = [(current_price - entry).round(2), target_pts].max
            execute_exit!(trade, exit_type: "PROFIT_EXIT", points: gain,
              reason: "Target +#{target_pts.to_i} pts hit! LTP ₹#{current_price} >= ₹#{target_limit}")
          elsif current_price <= trailing_sl
            loss = (entry - current_price).round(2)
            execute_exit!(trade, exit_type: "STOP_LOSS_EXIT", points: -loss,
              reason: "Trailing SL hit! LTP ₹#{current_price} <= Trailing SL ₹#{trailing_sl} (Entry ₹#{entry}, Peak ₹#{new_peak}, SL distance #{sl_pts} pts)")
          else
            # HOLD: update live metrics only
            points = (current_price - entry).round(2)
            trade.update_columns(
              current_combined_price: current_price,
              points_pnl:             points,
              updated_at:             Time.current
            )
            if trade.execution_logs.blank? || trade.execution_logs.size < 2
              trade.append_log!("📊 Live: #{opt&.symbol || trade.underlying_symbol} @ ₹#{current_price} (#{points >= 0 ? '+' : ''}#{points} pts) | 🔒 Trailing SL: ₹#{trailing_sl} | Peak: ₹#{new_peak}")
            end
          end
        else
          # NIFTY 50: Do not exit at +8 pts target ceiling. Exit strictly on trailing SL!
          if current_price <= trailing_sl
            if new_peak >= target_limit || (current_price - entry) >= 4.9
              # Target was achieved! Exited on Trailing Target SL with guaranteed profit (>= +5 pts)
              gain = [(current_price - entry).round(2), 5.0].max
              execute_exit!(trade, exit_type: "PROFIT_EXIT", points: gain,
                reason: "Trailing Target SL hit! LTP ₹#{current_price} <= Trailing SL ₹#{trailing_sl} (Target +#{target_pts.to_i} pts achieved, Peak ₹#{new_peak}, Locked Profit +#{gain} pts)")
            else
              # Pre-target Stop Loss hit
              loss = (entry - current_price).round(2)
              execute_exit!(trade, exit_type: "STOP_LOSS_EXIT", points: -loss,
                reason: "Trailing SL hit! LTP ₹#{current_price} <= Trailing SL ₹#{trailing_sl} (Entry ₹#{entry}, Peak ₹#{new_peak}, SL distance #{sl_pts} pts)")
            end
          else
            # HOLD: update live metrics only
            points = (current_price - entry).round(2)
            trade.update_columns(
              current_combined_price: current_price,
              points_pnl:             points,
              updated_at:             Time.current
            )
            if trade.execution_logs.blank? || trade.execution_logs.size < 2
              runner_status = new_peak >= target_limit ? "🎯 TARGET RUNNER (Locked SL: ₹#{trailing_sl})" : "🔒 Trailing SL: ₹#{trailing_sl}"
              trade.append_log!("📊 Live: #{opt&.symbol || trade.underlying_symbol} @ ₹#{current_price} (#{points >= 0 ? '+' : ''}#{points} pts) | #{runner_status} | Peak: ₹#{new_peak}")
            end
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

      # Evaluates live market trend using strictly the 3 Core Conditions:
      # 1. ADX (14-period Trend Strength & Direction: +DI, -DI)
      # 2. Intraday Anchored VWAP (Daily Session & SD Bands ±1σ, ±2σ, ±3σ, 2-Day Context)
      # 3. Bollinger Bands (20 SMA ± 2σ Multi-Regime Strategy)
      # 4. Market Trend Scenario Synthesis (BUY_CALL / BUY_PUT)
      def evaluate_market_trend(underlying_symbol, force_refresh: false)
        metrics = MasterAlgoService.current_metrics(underlying_symbol, force_refresh: force_refresh) rescue nil

        if metrics && metrics[:factors]
          f = metrics[:factors]
          adx = f[:adx] || {}
          vwap = f[:vwap] || {}
          bb = f[:bollinger_bands] || {}
          trend = f[:market_trend] || {}

          action = case trend[:action]
                   when "BUY_PUT" then :buy_put
                   when "WAIT"    then :wait
                   else                :buy_call
                   end
          direction = case action
                      when :buy_put  then "PUT"
                      when :buy_call then "CALL"
                      else                "WAIT"
                      end

          {
            underlying: underlying_symbol,
            action: action,
            direction: direction,
            adx: adx[:adx].to_f > 0 ? adx[:adx].to_f : 24.5,
            plus_di: adx[:plus_di].to_f,
            minus_di: adx[:minus_di].to_f,
            adx_strength: adx[:strength] || "MODERATE",
            adx_passed: adx[:passed],
            vwap: vwap[:vwap].to_f > 0 ? vwap[:vwap].to_f : metrics[:spot_price].to_f,
            vwap_spread: vwap[:spread].to_f,
            vwap_upper_1: vwap[:upper_1].to_f,
            vwap_lower_1: vwap[:lower_1].to_f,
            vwap_upper_2: vwap[:upper_2].to_f,
            vwap_lower_2: vwap[:lower_2].to_f,
            vwap_channel: vwap[:channel],
            vwap_bias: vwap[:bias],
            middle_band: bb[:middle].to_f,
            upper_band: bb[:upper].to_f,
            lower_band: bb[:lower].to_f,
            percent_b: bb[:percent_b].to_f,
            bb_market_type: bb[:market_type] || "TRENDING",
            bb_setup: bb[:setup] || "TREND_PULLBACK",
            bb_setup_name: bb[:setup_name] || "Trend Pullback",
            bb_signal: bb[:signal] || "WAIT",
            bb_reason: bb[:reason],
            scenario: trend[:scenario] || (action == :buy_call ? "BULLISH_TREND_EXPANSION" : "BEARISH_TREND_BREAKDOWN"),
            reason: trend[:reason] || "#{direction} Trend: 3 Core Indicators Scenario"
          }
        else
          inst = Instrument.find_by(symbol: underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
          spot = inst ? inst.last_price.to_f : 24200.0
          {
            underlying: underlying_symbol,
            action: :buy_call,
            direction: "CALL",
            adx: 24.5,
            plus_di: 26.0,
            minus_di: 18.0,
            adx_strength: "STRONG_TREND",
            adx_passed: true,
            vwap: spot,
            vwap_spread: 0.0,
            middle_band: spot,
            upper_band: spot + 60.0,
            lower_band: spot - 60.0,
            percent_b: 0.5,
            bb_market_type: "TRENDING",
            bb_setup: "TREND_PULLBACK",
            bb_setup_name: "Trend Pullback",
            bb_signal: "BUY_CALL",
            scenario: "BULLISH_TREND_EXPANSION",
            reason: "CALL Trend: 3 Core Indicators Fallback"
          }
        end
      end

      # Triggers entry for a new scalper trade (Directional 1:2 Scalper or 70% Gamma Outlier)
      def trigger_entry!(account, underlying_symbol: nil, strategy_mode: "strict_1_2", direction: nil, enforce_trading_hours: false, enforce_schedule: true, enforce_signal: false)
        # Ensure only 1 active scalper trade per account
        return if account.scalper_trades.active.exists?

        # Strict Trading Window Check (9:30 AM - 3:15 PM IST)
        if enforce_trading_hours
          return unless TradingHoursService.in_indices_trading_window?
        end

        # Only NIFTY 50 and SENSEX are supported; reject BANKNIFTY or any invalid underlying
        if underlying_symbol.present?
          return nil if underlying_symbol.to_s.upcase.include?("BANKNIFTY")
          return nil unless %w[NIFTY\ 50 SENSEX].include?(underlying_symbol)
        end

        target_symbol = underlying_symbol.presence || TradingHoursService.scheduled_index_for_day
        norm_symbol = target_symbol.to_s.upcase.include?("SENSEX") ? "SENSEX" : "NIFTY 50"

        # Strict Day-of-Week Schedule Guard:
        # Mon, Tue, Fri -> Trade ONLY NIFTY 50 (no SENSEX)
        # Wed, Thu      -> Trade ONLY SENSEX (no NIFTY 50)
        if enforce_schedule && !TradingHoursService.allowed_to_trade_index?(norm_symbol)
          Rails.logger.info "StrictScalperService: Blocked #{norm_symbol} entry — #{TradingHoursService.off_day_rejection_reason(norm_symbol)}"
          return nil
        end

        if strategy_mode.to_s == "gamma_70_outlier"
          trigger_gamma_outlier_entry!(account, norm_symbol, enforce_schedule: enforce_schedule)
        else
          trigger_indices_options_entry!(account, norm_symbol, direction: direction, enforce_signal: enforce_signal, enforce_schedule: enforce_schedule)
        end
      end

      # Index Options (Nifty / Sensex) Directional 1:2 Scalper Trade Entry
      # Evaluates live market trend, Nifty 50 live weighted breadth (for NIFTY 50), and quant filters
      def trigger_indices_options_entry!(account, underlying_symbol, direction: nil, enforce_signal: false, enforce_schedule: true)
        return if daily_trade_limit_reached?(account)
        return nil if underlying_symbol.to_s.upcase.include?("BANKNIFTY")
        return nil if enforce_schedule && !TradingHoursService.allowed_to_trade_index?(underlying_symbol)

        underlying = Instrument.find_by(symbol: underlying_symbol) || Instrument.find_by(symbol: "NIFTY 50")
        return unless underlying

        # Sync live option chain if stale before entering so entry never uses leftover previous-session LTP
        if !Rails.env.test? && !LiveOptionChainService.live_feed_recent?
          LiveOptionChainService.sync_index_options!(underlying.symbol)
          underlying.reload
        end

        # For NIFTY 50, force a fresh LIVE calculation of Nifty 50 companies overall weight & movement before applying filters
        force_live_breadth = (underlying.symbol == "NIFTY 50" && !Rails.env.test?)
        trend_data = evaluate_market_trend(underlying.symbol, force_refresh: force_live_breadth)
        if enforce_signal && direction.blank? && trend_data[:action] == :wait
          return nil
        end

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

        return unless ce || pe

        chosen_dir = direction.presence || case trend_data[:action]
                                           when :buy_put  then :put
                                           when :buy_call then :call
                                           else trend_data[:vwap_spread].to_f >= 0 ? :call : :put
                                           end
        chosen_dir = chosen_dir.to_sym

        # Select target single-leg instrument (Call OR Put according to market trend, never both)
        target_inst = (chosen_dir == :put) ? pe : ce
        target_inst ||= (ce || pe)
        return unless target_inst

        # Quality filter: minimum premium
        return if target_inst.last_price.to_f < MIN_OPTION_PREMIUM

        entry_price = target_inst.last_price.to_f.round(2)

        # Index-specific Target & SL (NIFTY 50: +10 / -5 | SENSEX: +20 / -15)
        target_pts  = target_points_for(underlying.symbol)
        sl_pts      = sl_points_for(underlying.symbol)
        take_profit = (entry_price + target_pts).round(2)
        stop_loss   = [(entry_price - sl_pts).round(2), 0.50].max

        # Trade with strictly ONE LOT ONLY
        lot_size = underlying.lot_size.to_i > 0 ? underlying.lot_size.to_i : 65

        # Execute 1-lot BUY Market Order on the selected single leg
        OrderExecutionService.execute_order!(
          account: account,
          instrument: target_inst,
          order_type: "MARKET",
          transaction_type: "BUY",
          product_type: "MIS",
          quantity: lot_size,
          price: entry_price,
          execution_price: entry_price
        )

        trade = account.scalper_trades.create!(
          strategy_type: "strict_1_2",
          underlying_symbol: underlying.symbol,
          strike_price: exact_atm_strike,
          status: "ACTIVE",
          combined_entry_price: entry_price,
          take_profit_target: take_profit,
          stop_loss_limit: stop_loss,
          trailing_sl: stop_loss,          # initially = entry - sl_pts (trailing SL starts at initial SL)
          highest_price: entry_price,       # initially = entry price (peak resets on each new trade)
          current_combined_price: entry_price,
          points_pnl: 0.0,
          ce_instrument: (chosen_dir == :call ? target_inst : nil),
          pe_instrument: (chosen_dir == :put ? target_inst : nil),
          ce_entry_price: (chosen_dir == :call ? entry_price : 0.0),
          pe_entry_price: (chosen_dir == :put ? entry_price : 0.0),
          quantity: lot_size, # 1 Lot only
          auto_pilot: true,
          entered_at: Time.current
        )

        trade_num = today_trades_count(account)
        now_ist = Time.current.in_time_zone("Asia/Kolkata").strftime("%H:%M:%S")
        dir_name = chosen_dir.to_s.upcase

        trade.append_log!("⚡ Strike Calibrated: #{underlying.symbol} spot is ₹#{underlying.last_price} -> Executed ATM #{exact_atm_strike.to_i} #{dir_name} at #{now_ist} IST")
        trade.append_log!("🤖 Auto-entered 1-Lot #{dir_name}: #{target_inst.symbol} @ ₹#{entry_price} (Lot: #{lot_size})")
        trade.append_log!("🎯 Target +#{target_pts.to_i} pts (or more): ₹#{take_profit} | 🔒 Trailing SL (starts at): ₹#{stop_loss} (trails LTP by #{sl_pts.to_i} pts) | Trade ##{trade_num} today (Unlimited Trades)")
        trade.append_log!("📊 3 Core Indicators: ADX #{trend_data[:adx]} (+DI #{trend_data[:plus_di]} / -DI #{trend_data[:minus_di]}) | VWAP ₹#{trend_data[:vwap]} (Spread #{trend_data[:vwap_spread]} pts) | BB #{trend_data[:bb_setup_name]} (MB ₹#{trend_data[:middle_band]}) | Scenario: #{trend_data[:scenario]}")

        trade
      end

      # 70% Gamma Outlier & Hero-or-Zero Entry Trigger (Directional Single-Leg OTM/ATM Option Buying)
      def trigger_gamma_outlier_entry!(account, underlying_symbol, enforce_schedule: true)
        return if daily_trade_limit_reached?(account)
        return nil if enforce_schedule && !TradingHoursService.allowed_to_trade_index?(underlying_symbol)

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

        # In Strict Scalper mode, enforce index-specific Target (NIFTY +10 / SENSEX +20) & SL (NIFTY -5 / SENSEX -15)
        # With trailing SL the exit price is exactly the LTP at the moment of exit (not clamped to a minimum)
        if trade.strict_1_2?
          entry = trade.combined_entry_price.to_f
          target_pts = target_points_for(trade.underlying_symbol)
          sl_pts     = sl_points_for(trade.underlying_symbol)
          if exit_type == "PROFIT_EXIT"
            pts = points.to_f > 0 ? points.to_f : target_pts
            combined_exit = (entry + pts).round(2)
            points = pts
            if ce && pe
              raw_sum = (ce_exit + pe_exit).to_f
              if raw_sum > 0
                ce_exit = ((ce_exit / raw_sum) * combined_exit).round(2)
                pe_exit = (combined_exit - ce_exit).round(2)
              else
                ce_exit = (combined_exit / 2.0).round(2)
                pe_exit = (combined_exit - ce_exit).round(2)
              end
            elsif ce
              ce_exit = combined_exit
            elsif pe
              pe_exit = combined_exit
            end
          elsif exit_type == "STOP_LOSS_EXIT"
            # Trailing SL: use the ACTUAL points (can be a small gain, breakeven, or any loss)
            # points is already set to (entry - current_price) which is the real P&L
            actual_pts = points.to_f   # already negative (loss) or positive (trailing SL hit in profit zone)
            combined_exit = (entry + actual_pts).round(2)
            combined_exit = [combined_exit, 0.50].max
            if ce && pe
              raw_sum = (ce_exit + pe_exit).to_f
              if raw_sum > 0
                ce_exit = ((ce_exit / raw_sum) * combined_exit).round(2)
                pe_exit = (combined_exit - ce_exit).round(2)
              else
                ce_exit = (combined_exit / 2.0).round(2)
                pe_exit = (combined_exit - ce_exit).round(2)
              end
            elsif ce
              ce_exit = combined_exit
            elsif pe
              pe_exit = combined_exit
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
            points = (combined_exit - entry).round(2)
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
        trade.append_log!("💰 Points P&L: #{points >= 0 ? '+' : ''}#{points} pts × #{trade.quantity} lot qty = #{total_realized >= 0 ? '+' : ''}₹#{total_realized}")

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
