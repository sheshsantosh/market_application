class TradingTerminalController < ApplicationController
  before_action :set_account
  before_action :set_global_indices

  def index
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

    @positions = @account.positions.open_positions.includes(:instrument)
    @closed_positions = @account.positions.closed_positions.includes(:instrument)
    @orders = @account.orders.recent.limit(50).includes(:instrument)
    @holdings = @account.holdings.includes(:instrument)

    # Active index for Scalper and filters (NIFTY 50, SENSEX)
    @active_underlying = if params[:underlying].present? && %w[SENSEX NIFTY\ 50].include?(params[:underlying])
                           params[:underlying]
                         elsif session[:scalper_underlying].present? && %w[SENSEX NIFTY\ 50].include?(session[:scalper_underlying])
                           session[:scalper_underlying]
                         elsif @selected_instrument&.underlying_symbol.present? && %w[SENSEX NIFTY\ 50].include?(@selected_instrument&.underlying_symbol)
                           @selected_instrument.underlying_symbol
                         elsif %w[SENSEX NIFTY\ 50].include?(@selected_instrument&.symbol)
                           @selected_instrument.symbol
                         else
                           "NIFTY 50"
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
    @daily_trade_limit = OptionsAlgo::StrictScalperService::MAX_DAILY_TRADES

    # 70% Gamma Outlier Scalper Model (Hero-or-Zero Expiry Analysis & SENSEX vs NIFTY Matrix)
    @scalper_strategy_mode = session[:scalper_strategy_mode] || "strict_1_2"
    @gamma_analysis = OptionsAlgo::GammaOutlierService.analyze(@active_underlying)
    @index_comparison = OptionsAlgo::GammaOutlierService.comparison_matrix

    # Pre-calculate summary stats
    @total_unrealized_pnl = @account.unrealized_pnl
    @total_realized_pnl = @account.realized_pnl
    @total_pnl = @account.total_pnl
    @available_margin = @account.available_margin
    @used_margin = @account.used_margin
  end

  def option_chain
    @underlying_symbol = params[:underlying] || "NIFTY 50"
    @underlying_symbol = "NIFTY 50" unless %w[NIFTY\ 50 SENSEX].include?(@underlying_symbol)
    @underlying = Instrument.find_by(symbol: @underlying_symbol) || @nifty

    # Ensure live exchange option chain is synced from live feed
    if @underlying
      LiveOptionChainService.sync_index_options!(@underlying_symbol, force: true)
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

    closest_atm_strike = strikes.min_by { |s| (s - @underlying.last_price).abs }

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
    @current_expiry = raw_options.first&.expiry_date&.strftime("%d %b") || "3 Nov"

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

