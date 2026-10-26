class ScalperController < ApplicationController
  allow_unauthenticated_access only: [:zone_analysis]
  before_action :set_account, except: [:zone_analysis]

  def toggle
    OptionsAlgo::StrictScalperService.toggle_auto_pilot!(@account)
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def set_underlying
    underlying = params[:underlying]
    if %w[NIFTY\ 50 BANKNIFTY SENSEX GOLD].include?(underlying)
      session[:scalper_underlying] = underlying
    end
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def enter
    underlying = params[:underlying] || session[:scalper_underlying] || "NIFTY 50"
    session[:scalper_underlying] = underlying
    in_window = TradingHoursService.in_trading_window?(underlying: underlying)
    trade = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: underlying)
    if trade
      msg = in_window ? "1:2 #{underlying} Scalper trade entered successfully (+10 Target / -5 SL)!" : "1:2 #{underlying} Scalper trade entered (Manual trigger outside configured trading window)."
      redirect_back fallback_location: root_path(tab: "scalper"), notice: msg
    else
      redirect_back fallback_location: root_path(tab: "scalper"), alert: "Active trade already in progress or trade could not be entered (check strike price vs SL conflict or trading window)."
    end
  end

  def square_off
    OptionsAlgo::StrictScalperService.square_off_scalper!(@account)
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def reset
    @account.scalper_trades.destroy_all
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def zone_analysis
    underlying = params[:underlying] || session[:scalper_underlying] || "NIFTY 50"
    spot = params[:spot]
    history = params[:history]
    history_15m = params[:history_15m]
    volumes_1m = params[:volumes_1m]
    vix = params[:vix]
    rsi = params[:rsi]

    if spot.present?
      service = OptionsAlgo::ZoneIndicatorService.new(
        spot.to_f,
        history,
        rsi ? rsi.to_f : nil,
        underlying_symbol: underlying,
        price_history_15m_json: history_15m,
        volume_history_1m_json: volumes_1m,
        current_vix: vix ? vix.to_f : nil
      )
      render json: service.execute_scalp_logic
    else
      analysis = OptionsAlgo::ZoneIndicatorService.current_analysis(underlying) || {}
      clean = analysis.except(:call_instrument, :put_instrument, :instrument)
      render json: clean
    end
  end

  private

  def set_account
    @account = current_account
  end
end

