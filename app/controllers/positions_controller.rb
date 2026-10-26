class PositionsController < ApplicationController
  def square_off
    position = Position.find(params[:id])
    OrderExecutionService.square_off_position!(position)
    redirect_back fallback_location: root_path(tab: "positions"), notice: "Position for #{position.instrument.symbol} squared off successfully."
  rescue StandardError => e
    redirect_back fallback_location: root_path(tab: "positions"), alert: "Failed to square off: #{e.message}"
  end

  def square_off_all
    account = current_account
    OrderExecutionService.square_off_all_positions!(account)
    redirect_back fallback_location: root_path(tab: "positions"), notice: "All open positions have been squared off."
  rescue StandardError => e
    redirect_back fallback_location: root_path(tab: "positions"), alert: "Failed to square off all positions: #{e.message}"
  end
end

