class OrdersController < ApplicationController
  def create
    account = current_account
    instrument = Instrument.find(order_params[:instrument_id])

    order = OrderExecutionService.place_order!(
      account: account,
      instrument: instrument,
      order_type: order_params[:order_type],
      transaction_type: order_params[:transaction_type],
      product_type: order_params[:product_type],
      quantity: order_params[:quantity],
      price: order_params[:price],
      trigger_price: order_params[:trigger_price]
    )

    respond_to do |format|
      if order.persisted? && order.status != "REJECTED"
        msg = "#{order.transaction_type} #{order.quantity} #{order.instrument.symbol} order #{order.status.downcase} at ₹#{order.average_price > 0 ? order.average_price : order.price}!"
        format.html { redirect_to root_path(instrument_id: instrument.id, tab: "orders"), notice: msg }
        format.json { render json: { status: "success", message: msg, order: order } }
      else
        error_msg = order.rejection_reason || "Could not place order: #{order.errors.full_messages.join(', ')}"
        format.html { redirect_to root_path(instrument_id: instrument.id), alert: error_msg }
        format.json { render json: { status: "error", message: error_msg }, status: :unprocessable_entity }
      end
    end
  rescue StandardError => e
    respond_to do |format|
      format.html { redirect_to root_path, alert: "Order failed: #{e.message}" }
      format.json { render json: { status: "error", message: e.message }, status: :unprocessable_entity }
    end
  end

  def cancel
    order = Order.find(params[:id])
    if OrderExecutionService.cancel_order!(order)
      flash[:notice] = "Order ##{order.order_id} cancelled."
    else
      flash[:alert] = "Unable to cancel order."
    end
    redirect_back fallback_location: root_path(tab: "orders")
  end

  private

  def order_params
    params.require(:order).permit(:instrument_id, :order_type, :transaction_type, :product_type, :quantity, :price, :trigger_price)
  end
end

