class TradingTerminalController < ApplicationController
  allow_unauthenticated_access only: [:notifications_live]
  before_action :set_account, except: [:notifications_live]
  before_action :set_global_indices, except: [:notifications_live]

  def index
    # Intercept incoming FYERS OAuth authorization code from redirect URL (e.g. http://127.0.0.1:3000?auth_code=...)
    if params[:auth_code].present? || (params[:code].present? && params[:state].present?)
      code = params[:auth_code] || params[:code]
      result = FyersService.validate_auth_code(code)
      if result["s"] == "ok" && result["access_token"].present?
        flash.now[:notice] = "🎉 FYERS Account (8YIANFIFY1-200) authenticated successfully! Live market feed active."
      else
        flash.now[:alert] = "FYERS Login Error: #{result['message']}"
      end
    end

    @active_tab = params[:tab] || "terminal"
    @category = params[:category] || "all"

    @selected_instrument = if params[:symbol].present?
                             Instrument.find_by(symbol: params[:symbol])
                           elsif params[:instrument_id].present?
                             Instrument.find_by(id: params[:instrument_id])
                           elsif @active_tab == "scalper" && session[:scalper_underlying].present?
                             Instrument.find_by(symbol: session[:scalper_underlying])
                           end
    @selected_instrument ||= @nifty || Instrument.indices.first

    @instruments = case @category
                   when "indices"
                     Instrument.indices
                   when "nifty_options"
                     Instrument.where(underlying_symbol: "NIFTY 50")
                   when "sensex_options"
                     Instrument.where(underlying_symbol: "SENSEX")
                   else
                     Instrument.indices.or(Instrument.where(underlying_symbol: ["NIFTY 50", "SENSEX"]))
                   end.order(:symbol)

    # Date filter for Orders & Positions: strictly current day by default
    @date_filter = params[:date_filter].presence || "today"
    if @date_filter == "all"
      @positions = @account.positions.open_positions.includes(:instrument)
      @closed_positions = @account.positions.closed_positions.includes(:instrument)
      @orders = @account.orders.recent.limit(50).includes(:instrument)
    else
      @positions = @account.positions.open_positions.today.includes(:instrument)
      @closed_positions = @account.positions.closed_positions.today.includes(:instrument)
      @orders = @account.orders.today.recent.includes(:instrument)
    end
    @holdings = @account.holdings.includes(:instrument)
    @active_scalper_trades = ScalperTrade.active.to_a

    # Active index for Scalper and filters (Mon/Tue/Fri -> NIFTY 50 | Wed/Thu -> SENSEX)
    @after_market_close = TradingHoursService.after_market_close?
    @scheduled_index = TradingHoursService.scheduled_index_for_day
    @schedule_description = TradingHoursService.schedule_description

    @active_underlying = if params[:underlying].present? && %w[SENSEX NIFTY\ 50].include?(params[:underlying])
                           params[:underlying]
                         elsif @active_tab == "scalper"
                           @scheduled_index
                         elsif session[:scalper_underlying].present? && %w[SENSEX NIFTY\ 50].include?(session[:scalper_underlying]) && TradingHoursService.allowed_to_trade_index?(session[:scalper_underlying])
                           session[:scalper_underlying]
                         elsif @selected_instrument&.underlying_symbol.present? && %w[SENSEX NIFTY\ 50].include?(@selected_instrument&.underlying_symbol)
                           @selected_instrument.underlying_symbol
                         elsif %w[SENSEX NIFTY\ 50].include?(@selected_instrument&.symbol)
                           @selected_instrument.symbol
                         else
                           @scheduled_index
                         end
    session[:scalper_underlying] = @active_underlying

    # Default index filter to the currently active instrument unless user explicitly clicked a filter
    @index_filter = if params[:index_filter].present?
                      params[:index_filter]
                    elsif @active_underlying.include?("SENSEX")
                      "SENSEX"
                    elsif @active_underlying.include?("NIFTY")
                      "NIFTY"
                    else
                      "all"
                    end

    case @index_filter
    when "NIFTY"
      @positions = @positions.joins(:instrument).where("instruments.symbol LIKE 'NIFTY%'")
      @closed_positions = @closed_positions.joins(:instrument).where("instruments.symbol LIKE 'NIFTY%'")
      @orders = @orders.joins(:instrument).where("instruments.symbol LIKE 'NIFTY%'")
    when "SENSEX"
      @positions = @positions.joins(:instrument).where("instruments.symbol LIKE 'SENSEX%' OR instruments.underlying_symbol = 'SENSEX'")
      @closed_positions = @closed_positions.joins(:instrument).where("instruments.symbol LIKE 'SENSEX%' OR instruments.underlying_symbol = 'SENSEX'")
      @orders = @orders.joins(:instrument).where("instruments.symbol LIKE 'SENSEX%' OR instruments.underlying_symbol = 'SENSEX'")
    end

    # Pre-fetch and guarantee live calibrated ATM options matching exact spot price on chart
    if @selected_instrument&.index?
      @atm_strike, @atm_ce, @atm_pe = MarketDataService.ensure_live_options_for_index!(@selected_instrument)
    end

    # 1:2 Strict Scalper Algo state & Daily 5-Trades Cap
    @active_scalper = @account.scalper_trades.active.last
    @scalper_trades = @account.scalper_trades.recent.limit(25).includes(:ce_instrument, :pe_instrument)
    @scalper_win_count = @account.scalper_trades.where(status: "PROFIT_EXIT").count
    @scalper_loss_count = @account.scalper_trades.where(status: "STOP_LOSS_EXIT").count
    @scalper_total_points = @account.scalper_trades.completed.sum(:points_pnl)
    @scalper_realized_pnl = @account.scalper_trades.completed.sum(:realized_pnl)
    @scalper_auto_pilot = @scalper_trades.first ? @scalper_trades.first.auto_pilot : true
    @trading_window_active = TradingHoursService.in_trading_window?
    @trading_session_name = TradingHoursService.current_session_name
    @institutional_flow = InstitutionalFlowService.current_flow
    @zone_analysis = OptionsAlgo::ZoneIndicatorService.current_analysis(@active_underlying)
    @live_vix = MarketDataService.live_india_vix

    # Comprehensive Multi-Factor Live Quant Metrics (VIX, IV, Delta, Theta, OI/PCR, Volume, FII/DII)
    @master_algo = OptionsAlgo::MasterAlgoService.current_metrics(@active_underlying)
    @daily_trades_count = OptionsAlgo::StrictScalperService.today_trades_count(@account)
    @daily_trades_remaining = OptionsAlgo::StrictScalperService.daily_trades_remaining(@account)
    @daily_trade_limit = OptionsAlgo::StrictScalperService::MAX_DAILY_TRADES || "Unlimited"

    # 70% Gamma Outlier Scalper Model (Hero-or-Zero Expiry Analysis & SENSEX vs NIFTY Matrix)
    @scalper_strategy_mode = session[:scalper_strategy_mode] || "strict_1_2"
    @gamma_analysis = OptionsAlgo::GammaOutlierService.analyze(@active_underlying)
    @index_comparison = OptionsAlgo::GammaOutlierService.comparison_matrix

    # Performance Tab & Day-Wise Breakdown (History with Date)
    @all_completed_scalper_trades = @account.scalper_trades.completed.order(created_at: :desc).includes(:ce_instrument, :pe_instrument)
    @perf_total_trades = @all_completed_scalper_trades.count
    @perf_win_count = @all_completed_scalper_trades.where(status: "PROFIT_EXIT").count
    @perf_loss_count = @all_completed_scalper_trades.where(status: "STOP_LOSS_EXIT").count
    @perf_win_rate = @perf_total_trades > 0 ? ((@perf_win_count.to_f / @perf_total_trades) * 100).round(1) : 0.0
    @perf_realized_pnl = @all_completed_scalper_trades.sum(:realized_pnl).to_f.round(2)
    @perf_gross_profit = @all_completed_scalper_trades.where("realized_pnl > 0").sum(:realized_pnl).to_f.round(2)
    @perf_gross_loss = @all_completed_scalper_trades.where("realized_pnl < 0").sum(:realized_pnl).to_f.abs.round(2)
    @perf_profit_factor = @perf_gross_loss > 0 ? (@perf_gross_profit / @perf_gross_loss).round(2) : (@perf_gross_profit > 0 ? 99.9 : 0.0)
    @perf_avg_trade_pnl = @perf_total_trades > 0 ? (@perf_realized_pnl / @perf_total_trades).round(2) : 0.0

    # Group completed trades day-wise with Date (Asia/Kolkata)
    @day_wise_performance = @all_completed_scalper_trades.group_by do |trade|
      trade.entered_at&.in_time_zone("Asia/Kolkata")&.to_date || trade.created_at.in_time_zone("Asia/Kolkata").to_date
    end.map do |date, trades|
      wins = trades.count { |t| t.status == "PROFIT_EXIT" }
      losses = trades.count { |t| t.status == "STOP_LOSS_EXIT" }
      win_pct = trades.size > 0 ? ((wins.to_f / trades.size) * 100).round(1) : 0.0
      gross_prof = trades.select { |t| t.realized_pnl.to_f > 0 }.sum { |t| t.realized_pnl.to_f }.round(2)
      gross_los  = trades.select { |t| t.realized_pnl.to_f < 0 }.sum { |t| t.realized_pnl.to_f.abs }.round(2)
      net_pnl    = trades.sum { |t| t.realized_pnl.to_f }.round(2)
      net_pts    = trades.sum { |t| t.points_pnl.to_f }.round(2)

      {
        date: date,
        formatted_date: date.strftime("%d %b %Y (%a)"),
        trades_count: trades.size,
        wins: wins,
        losses: losses,
        win_rate: win_pct,
        gross_profit: gross_prof,
        gross_loss: gross_los,
        net_pnl: net_pnl,
        net_points: net_pts,
        trades: trades
      }
    end.sort_by { |d| d[:date] }.reverse

    # Pre-calculate summary stats
    @total_unrealized_pnl = @account.unrealized_pnl
    @total_realized_pnl = @account.realized_pnl
    @total_pnl = @account.total_pnl
    @available_margin = @account.available_margin
    @used_margin = @account.used_margin


    # Live NSE & BSE Company Stock News Notifications (Strictly Latest 15 Records)
    @notification_limit = StockNewsService::MAX_RECORDS
    @stock_news = if @active_tab == "notifications"
                    StockNewsService.latest_news(limit: @notification_limit, force_refresh: params[:refresh_news].present?)
                  else
                    []
                  end
  end

  def notifications_live
    news = StockNewsService.latest_news(limit: StockNewsService::MAX_RECORDS, force_refresh: params[:force].present?)
    render json: {
      count: news.size,
      limit: StockNewsService::MAX_RECORDS,
      updated_at: Time.current.in_time_zone("Asia/Kolkata").strftime("%I:%M:%S %p IST"),
      news: news
    }
  end

  def option_chain
    @underlying_symbol = params[:underlying] || "NIFTY 50"
    @underlying_symbol = "NIFTY 50" unless %w[NIFTY\ 50 SENSEX].include?(@underlying_symbol)
    @underlying = Instrument.find_by(symbol: @underlying_symbol) || @nifty

    # Ensure live exchange option chain is synced without freezing the web request
    if @underlying
      LiveOptionChainService.sync_index_options!(@underlying_symbol)
      @underlying.reload
    end

    step = @underlying_symbol == "SENSEX" ? 100 : 50

    atm_strike = (@underlying.last_price / step.to_f).round * step
    min_strike = atm_strike - (10 * step)
    max_strike = atm_strike + (10 * step)

    raw_options = Instrument.where(underlying_symbol: @underlying_symbol)
                            .where(strike_price: min_strike..max_strike)
                            .order(:strike_price)
    strikes = raw_options.pluck(:strike_price).compact.uniq.sort

    # If strikes in range are incomplete (expected 21 strikes: 10 ITM, 1 ATM, 10 OTM),
    # generate and calibrate them immediately so the table is continuous and accurate
    if strikes.count < 21
      MarketDataService.generate_options_for_index!(@underlying)
      MarketDataService.update_options_pricing!([@underlying_symbol])
      raw_options = Instrument.where(underlying_symbol: @underlying_symbol)
                              .where(strike_price: min_strike..max_strike)
                              .order(:strike_price)
      strikes = raw_options.pluck(:strike_price).compact.uniq.sort
    end

    closest_atm_strike = atm_strike

    @chain_rows = strikes.map do |strike|
      ce = raw_options.find { |o| o.strike_price == strike && o.call_option? }
      pe = raw_options.find { |o| o.strike_price == strike && o.put_option? }
      {
        strike: strike,
        is_atm: (strike == closest_atm_strike),
        call: ce,
        put: pe
      }
    end

    # Metrics matching Zerodha Kite Option Chain summary
    @total_call_oi = raw_options.select(&:call_option?).sum { |o| o.open_interest.to_i }
    @total_put_oi  = raw_options.select(&:put_option?).sum { |o| o.open_interest.to_i }
    @total_call_vol = raw_options.select(&:call_option?).sum { |o| o.volume.to_i }
    @total_put_vol  = raw_options.select(&:put_option?).sum { |o| o.volume.to_i }
    @pcr = @total_call_oi > 0 ? (@total_put_oi.to_f / @total_call_oi).round(2) : 1.05

    # True Max Pain calculation across strikes
    @max_pain = strikes.min_by do |target_strike|
      strikes.sum do |s|
        ce = raw_options.find { |o| o.strike_price == s && o.call_option? }
        pe = raw_options.find { |o| o.strike_price == s && o.put_option? }
        ce_loss = (s < target_strike && ce) ? ce.open_interest.to_i * (target_strike - s) : 0
        pe_loss = (s > target_strike && pe) ? pe.open_interest.to_i * (s - target_strike) : 0
        ce_loss + pe_loss
      end
    end || closest_atm_strike

    @vix = Instrument.find_by(symbol: "INDIA VIX")
    @atm_iv = (@vix&.last_price.to_f > 0 ? @vix.last_price.to_f : 15.62).round(2)

    # Real Live Weekly & Monthly Expiries directly from FYERS (never manual)
    all_fyers_expiries = FyersService.fetch_weekly_expiries(@underlying_symbol)
    @available_expiries = all_fyers_expiries.first(4)
    @current_expiry = raw_options.first&.expiry_date&.strftime("%d %b") || @available_expiries.first&.dig(:label)

    @active_scalper = @account.scalper_trades.active.last
    @institutional_flow = InstitutionalFlowService.current_flow
    @zone_analysis = OptionsAlgo::ZoneIndicatorService.current_analysis(@underlying_symbol)

    render :option_chain
  end

  private

  def set_account
    @account = current_account
  end

  def set_global_indices
    @nifty = Instrument.find_by(symbol: "NIFTY 50")
    @sensex = Instrument.find_by(symbol: "SENSEX")
    @vix = Instrument.find_by(symbol: "INDIA VIX")
  end
end

