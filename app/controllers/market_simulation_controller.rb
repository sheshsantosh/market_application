class MarketSimulationController < ApplicationController
  allow_unauthenticated_access only: [:tick, :live_feed]
  skip_before_action :verify_authenticity_token, only: [:tick]

  def tick
    underlying = params[:underlying].presence || session[:scalper_underlying].presence || "NIFTY 50"
    strategy_mode = params[:strategy_mode].presence || session[:scalper_strategy_mode].presence || "strict_1_2"
    MarketDataService.update_live_market!(underlying)
    # Automated processing of 1:2 strict scalper without requiring manual user action
    account = current_account
    if account
      OptionsAlgo::StrictScalperService.process_account!(account, underlying_symbol: underlying, strategy_mode: strategy_mode)
    end
    render_market_state
  end

  def live_feed
    render_market_state
  end

  private

  def render_market_state
    account = current_account
    account.reload if account
    nifty = Instrument.find_by(symbol: "NIFTY 50")
    sensex = Instrument.find_by(symbol: "SENSEX")
    vix = Instrument.find_by(symbol: "INDIA VIX")
    flow = InstitutionalFlowService.current_flow rescue nil

    open_pos = account.positions.open_positions.today.includes(:instrument)

    instruments_data = Instrument.pluck(:id, :symbol, :last_price, :change, :change_percent, :high_price, :low_price, :volume).map do |id, sym, ltp, chg, chg_pct, high, low, vol|
      {
        id: id,
        symbol: sym,
        last_price: ltp.to_f,
        change: chg.to_f,
        change_percent: chg_pct.to_f,
        high_price: high.to_f,
        low_price: low.to_f,
        volume: vol
      }
    end

    positions_data = open_pos.map do |p|
      inst = p.instrument
      next unless inst
      pts = p.points_movement.to_f
      pnl = (pts * p.quantity.abs).round(2)
      {
        id: p.id,
        instrument_id: p.instrument_id,
        symbol: inst.symbol,
        quantity: p.quantity,
        buy_price: p.average_buy_price.to_f,
        sell_price: p.average_sell_price.to_f,
        points: pts,
        unrealized_pnl: pnl,
        pnl_percentage: p.pnl_percentage.to_f,
        last_price: inst.last_price.to_f,
        current_value: p.current_value.to_f
      }
    end.compact

    active_scalper = account.scalper_trades.active.last || account.scalper_trades.recent.first
    scalper_data = active_scalper&.as_live_json || {}
    scalper_data[:daily_trades_count] = OptionsAlgo::StrictScalperService.today_trades_count(account)
    scalper_data[:daily_trade_limit] = OptionsAlgo::StrictScalperService::MAX_DAILY_TRADES
    scalper_data[:daily_trades_remaining] = OptionsAlgo::StrictScalperService.daily_trades_remaining(account)
    scalper_data[:daily_limit_reached] = OptionsAlgo::StrictScalperService.daily_trade_limit_reached?(account)

    trading_window_info = {
      is_active: TradingHoursService.in_trading_window?,
      session_name: TradingHoursService.current_session_name,
      summary: TradingHoursService.window_summary,
      active_segment: TradingHoursService.active_market_segment,
      indices_active: TradingHoursService.in_indices_trading_window?,
      exchange_open: TradingHoursService.in_exchange_hours?
    }
    scalper_data[:trading_window] = trading_window_info

    render json: {
      timestamp: Time.current.to_i,
      trading_window: trading_window_info,
      indices: {
        nifty: { price: nifty&.last_price.to_f, change: nifty&.change.to_f, change_percent: nifty&.change_percent.to_f, high: nifty&.high_price.to_f, low: nifty&.low_price.to_f },
        sensex: { price: sensex&.last_price.to_f, change: sensex&.change.to_f, change_percent: sensex&.change_percent.to_f, high: sensex&.high_price.to_f, low: sensex&.low_price.to_f },
        vix: { price: vix&.last_price.to_f, change: vix&.change.to_f, change_percent: vix&.change_percent.to_f, high: vix&.high_price.to_f, low: vix&.low_price.to_f }
      },
      institutional_flow: {
        fii_net: flow&.fii_net.to_f,
        dii_net: flow&.dii_net.to_f,
        total_net: flow&.total_net.to_f,
        sentiment: flow&.sentiment || "NEUTRAL",
        pcr: flow&.pcr_ratio.to_f || 1.0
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

