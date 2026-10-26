class MarketSimulationController < ApplicationController
  skip_before_action :verify_authenticity_token, only: [:tick]

  def tick
    MarketDataService.update_live_market!
    # Automated processing of 1:2 strict scalper without requiring manual user action
    account = current_account
    if account
      underlying = params[:underlying].presence || session[:scalper_underlying].presence || "NIFTY 50"
      OptionsAlgo::StrictScalperService.process_account!(account, underlying_symbol: underlying)
    end
    render_market_state
  end

  def live_feed
    render_market_state
  end

  private

  def render_market_state
    account = current_account
    nifty = Instrument.find_by(symbol: "NIFTY 50")
    sensex = Instrument.find_by(symbol: "SENSEX")
    banknifty = Instrument.find_by(symbol: "BANKNIFTY")
    gold = Instrument.find_by(symbol: "GOLD") || Instrument.find_by(symbol: "GOLDM")

    open_pos = account.positions.open_positions.includes(:instrument)

    instruments_data = Instrument.all.map do |inst|
      {
        id: inst.id,
        symbol: inst.symbol,
        last_price: inst.last_price.to_f,
        change: inst.change.to_f,
        change_percent: inst.change_percent.to_f,
        high_price: inst.high_price.to_f,
        low_price: inst.low_price.to_f,
        volume: inst.volume
      }
    end

    positions_data = open_pos.map do |p|
      {
        id: p.id,
        instrument_id: p.instrument_id,
        symbol: p.instrument.symbol,
        unrealized_pnl: p.unrealized_pnl,
        pnl_percentage: p.pnl_percentage,
        last_price: p.instrument.last_price.to_f,
        current_value: p.current_value.to_f
      }
    end

    active_scalper = account.scalper_trades.active.last || account.scalper_trades.recent.first
    scalper_data = active_scalper&.as_live_json
    trading_window_info = {
      is_active: TradingHoursService.in_trading_window?,
      session_name: TradingHoursService.current_session_name,
      summary: TradingHoursService.window_summary,
      active_segment: TradingHoursService.active_market_segment,
      indices_active: TradingHoursService.in_indices_trading_window?,
      mcx_active: TradingHoursService.in_gold_trading_window?,
      mcx_session_name: TradingHoursService.current_mcx_session_name
    }
    scalper_data[:trading_window] = trading_window_info if scalper_data

    render json: {
      timestamp: Time.current.to_i,
      trading_window: trading_window_info,
      indices: {
        nifty: { price: nifty&.last_price.to_f, change: nifty&.change.to_f, change_percent: nifty&.change_percent.to_f, high: nifty&.high_price.to_f, low: nifty&.low_price.to_f },
        sensex: { price: sensex&.last_price.to_f, change: sensex&.change.to_f, change_percent: sensex&.change_percent.to_f, high: sensex&.high_price.to_f, low: sensex&.low_price.to_f },
        banknifty: { price: banknifty&.last_price.to_f, change: banknifty&.change.to_f, change_percent: banknifty&.change_percent.to_f, high: banknifty&.high_price.to_f, low: banknifty&.low_price.to_f },
        gold: { price: gold&.last_price.to_f, change: gold&.change.to_f, change_percent: gold&.change_percent.to_f, high: gold&.high_price.to_f, low: gold&.low_price.to_f }
      },
      account: {
        available_margin: account.available_margin,
        used_margin: account.used_margin,
        unrealized_pnl: account.unrealized_pnl,
        realized_pnl: account.realized_pnl,
        total_pnl: account.total_pnl,
        total_equity: account.total_equity
      },
      scalper: scalper_data,
      positions: positions_data,
      instruments: instruments_data
    }
  end
end

