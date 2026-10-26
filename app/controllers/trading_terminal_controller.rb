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
                           elsif @category.in?(%w[mcx commodities]) || params[:index_filter] == "MCX"
                             @gold_mcx || Instrument.find_by(symbol: "GOLD")
                           end
    @selected_instrument ||= @nifty || @gold_mcx || Instrument.first

    @instruments = case @category
                   when "indices"
                     Instrument.indices
                   when "equities"
                     Instrument.equities
                   when "mcx", "commodities"
                     Instrument.where(exchange: "MCX")
                   when "nifty_options"
                     Instrument.where(underlying_symbol: "NIFTY 50")
                   when "banknifty_options"
                     Instrument.where(underlying_symbol: "BANKNIFTY")
                   when "sensex_options"
                     Instrument.where(underlying_symbol: "SENSEX")
                   else
                     Instrument.where(instrument_type: %w[index equity commodity]).or(Instrument.favorites).or(Instrument.where(exchange: "MCX"))
                   end.order(:symbol)

    @positions = @account.positions.open_positions.includes(:instrument)
    @closed_positions = @account.positions.closed_positions.includes(:instrument)
    @orders = @account.orders.recent.limit(50).includes(:instrument)
    @holdings = @account.holdings.includes(:instrument)

    # Active index for Scalper and filters (NIFTY 50, BANKNIFTY, SENSEX)
    @active_underlying = if params[:underlying].present?
                           params[:underlying]
                         elsif @selected_instrument&.underlying_symbol.present?
                           @selected_instrument.underlying_symbol
                         elsif %w[SENSEX BANKNIFTY].include?(@selected_instrument&.symbol)
                           @selected_instrument.symbol
                         elsif @selected_instrument&.symbol == "NIFTY 50"
                           "NIFTY 50"
                         else
                           session[:scalper_underlying] || "NIFTY 50"
                         end
    session[:scalper_underlying] = @active_underlying

    # Default index filter to the currently active instrument unless user explicitly clicked a filter
    @index_filter = if params[:index_filter].present?
                      params[:index_filter]
                    elsif @selected_instrument&.exchange == "MCX" || params[:category].in?(%w[mcx commodities])
                      "MCX"
                    elsif @active_underlying.include?("SENSEX")
                      "SENSEX"
                    elsif @active_underlying.include?("BANKNIFTY")
                      "BANKNIFTY"
                    elsif @active_underlying.include?("NIFTY")
                      "NIFTY"
                    else
                      "all"
                    end

    case @index_filter
    when "MCX"
      @positions = @positions.joins(:instrument).where("instruments.exchange = 'MCX'")
      @closed_positions = @closed_positions.joins(:instrument).where("instruments.exchange = 'MCX'")
      @orders = @orders.joins(:instrument).where("instruments.exchange = 'MCX'")
    when "NIFTY"
      @positions = @positions.joins(:instrument).where("instruments.symbol LIKE 'NIFTY%' AND instruments.symbol NOT LIKE 'BANKNIFTY%'")
      @closed_positions = @closed_positions.joins(:instrument).where("instruments.symbol LIKE 'NIFTY%' AND instruments.symbol NOT LIKE 'BANKNIFTY%'")
      @orders = @orders.joins(:instrument).where("instruments.symbol LIKE 'NIFTY%' AND instruments.symbol NOT LIKE 'BANKNIFTY%'")
    when "BANKNIFTY"
      @positions = @positions.joins(:instrument).where("instruments.symbol LIKE 'BANKNIFTY%' OR instruments.underlying_symbol = 'BANKNIFTY'")
      @closed_positions = @closed_positions.joins(:instrument).where("instruments.symbol LIKE 'BANKNIFTY%' OR instruments.underlying_symbol = 'BANKNIFTY'")
      @orders = @orders.joins(:instrument).where("instruments.symbol LIKE 'BANKNIFTY%' OR instruments.underlying_symbol = 'BANKNIFTY'")
    when "SENSEX"
      @positions = @positions.joins(:instrument).where("instruments.symbol LIKE 'SENSEX%' OR instruments.underlying_symbol = 'SENSEX'")
      @closed_positions = @closed_positions.joins(:instrument).where("instruments.symbol LIKE 'SENSEX%' OR instruments.underlying_symbol = 'SENSEX'")
      @orders = @orders.joins(:instrument).where("instruments.symbol LIKE 'SENSEX%' OR instruments.underlying_symbol = 'SENSEX'")
    end

    # Pre-fetch ATM options for the active index so user can quickly scalp CE/PE
    if @selected_instrument&.index?
      step = case @selected_instrument.symbol
             when "NIFTY 50" then 50.0
             when "BANKNIFTY" then 100.0
             when "SENSEX" then 100.0
             else 50.0
             end
      ideal_strike = (@selected_instrument.last_price.to_f / step).round * step
      available_strikes = Instrument.where(underlying_symbol: @selected_instrument.symbol).pluck(:strike_price).uniq.compact
      closest_strike = available_strikes.min_by { |s| (s - ideal_strike).abs } || ideal_strike

      @atm_strike = closest_strike
      @atm_ce = Instrument.find_by(underlying_symbol: @selected_instrument.symbol, strike_price: closest_strike, instrument_type: "option_ce")
      @atm_pe = Instrument.find_by(underlying_symbol: @selected_instrument.symbol, strike_price: closest_strike, instrument_type: "option_pe")
    end

    # 1:2 Strict Scalper Algo state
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

    # Pre-calculate summary stats
    @total_unrealized_pnl = @account.unrealized_pnl
    @total_realized_pnl = @account.realized_pnl
    @total_pnl = @account.total_pnl
    @available_margin = @account.available_margin
    @used_margin = @account.used_margin
  end

  def option_chain
    @underlying_symbol = params[:underlying] || "NIFTY 50"
    @underlying = Instrument.find_by(symbol: @underlying_symbol) || @nifty

    step = case @underlying_symbol
           when "NIFTY 50" then 50
           when "BANKNIFTY" then 100
           when "SENSEX" then 100
           else 50
           end
    atm_strike = (@underlying.last_price / step.to_f).round * step
    min_strike = atm_strike - (6 * step)
    max_strike = atm_strike + (6 * step)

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
    @banknifty = Instrument.find_by(symbol: "BANKNIFTY")
    @gold_mcx = Instrument.find_by(symbol: "GOLD") || Instrument.find_by(symbol: "GOLDM")
  end
end

