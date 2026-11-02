class ScalperController < ApplicationController
  allow_unauthenticated_access only: [:zone_analysis, :gamma_analysis]
  before_action :set_account, except: [:zone_analysis, :gamma_analysis]

  def toggle
    OptionsAlgo::StrictScalperService.toggle_auto_pilot!(@account)
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def set_underlying
    underlying = params[:underlying]
    if %w[NIFTY\ 50 SENSEX].include?(underlying)
      session[:scalper_underlying] = underlying
    end
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def set_strategy_mode
    mode = params[:strategy_mode].presence || params[:mode].presence
    if %w[strict_1_2 gamma_70_outlier].include?(mode)
      session[:scalper_strategy_mode] = mode
    end
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def enter
    underlying = params[:underlying] || session[:scalper_underlying] || "NIFTY 50"
    underlying = "NIFTY 50" unless %w[NIFTY\ 50 SENSEX].include?(underlying)
    session[:scalper_underlying] = underlying
    mode = params[:strategy_mode] || session[:scalper_strategy_mode] || "strict_1_2"

    if OptionsAlgo::StrictScalperService.daily_trade_limit_reached?(@account)
      redirect_back fallback_location: root_path(tab: "scalper"),
                    alert: "Daily Trade Limit Reached (5/5 trades completed today). No more trades allowed today."
      return
    end

    trade = OptionsAlgo::StrictScalperService.trigger_entry!(@account, underlying_symbol: underlying, strategy_mode: mode)
    if trade
      trade_num = OptionsAlgo::StrictScalperService.today_trades_count(@account)
      strategy_name = trade.gamma_outlier? ? "70% Gamma Outlier (Hero-or-Zero)" : "1:2 Strict Scalper (+10 / -5)"
      msg = "#{strategy_name} trade entered successfully on #{underlying}! (Trade #{trade_num} of #{OptionsAlgo::StrictScalperService::MAX_DAILY_TRADES} today)"
      redirect_back fallback_location: root_path(tab: "scalper"), notice: msg
    else
      redirect_back fallback_location: root_path(tab: "scalper"),
                    alert: "Active trade already in progress or trade could not be entered (check strike price vs SL conflict or daily limit)."
    end
  end

  def square_off
    OptionsAlgo::StrictScalperService.square_off_scalper!(@account)
    redirect_back fallback_location: root_path(tab: "scalper")
  end

  def reset
    @account.orders.destroy_all
    @account.positions.destroy_all
    @account.scalper_trades.destroy_all
    @account.holdings.destroy_all
    @account.update!(cash_balance: 100_000.0, realized_pnl: 0.0)
    redirect_back fallback_location: root_path(tab: "scalper"), notice: "All trading records destroyed. Clean initial state restored (Daily 5 trades limit reset)."
  end

  def gamma_analysis
    underlying = params[:underlying] || session[:scalper_underlying] || "NIFTY 50"
    analysis = OptionsAlgo::GammaOutlierService.analyze(underlying)
    clean = analysis.except(:call_instrument, :put_instrument)
    if clean.dig(:recommended_strike, :instrument)
      clean[:recommended_strike][:instrument_id] = clean[:recommended_strike][:instrument].id
      clean[:recommended_strike].delete(:instrument)
    end
    render json: clean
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

