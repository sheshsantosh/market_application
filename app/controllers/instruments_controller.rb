class InstrumentsController < ApplicationController
  before_action :set_instrument

  def show
    render json: {
      id: @instrument.id,
      symbol: @instrument.symbol,
      name: @instrument.name,
      exchange: @instrument.exchange,
      instrument_type: @instrument.instrument_type,
      lot_size: @instrument.lot_size,
      tick_size: @instrument.tick_size,
      last_price: @instrument.last_price,
      change: @instrument.change,
      change_percent: @instrument.change_percent,
      high_price: @instrument.high_price,
      low_price: @instrument.low_price,
      open_price: @instrument.open_price,
      previous_close: @instrument.previous_close,
      volume: @instrument.volume,
      open_interest: @instrument.open_interest,
      implied_volatility: @instrument.implied_volatility
    }
  end

  def candles
    timeframe = params[:timeframe] || "5m"
    count = (params[:count] || 80).to_i
    candles_data = MarketDataService.historical_candles(@instrument, timeframe: timeframe, count: count)
    render json: candles_data
  end

  def depth
    render json: @instrument.market_depth
  end

  private

  def set_instrument
    @instrument = Instrument.find(params[:id])
  end
end

