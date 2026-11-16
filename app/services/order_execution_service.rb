class OrderExecutionService
  def self.place_order!(account:, instrument:, order_type:, transaction_type:, product_type:, quantity:, price: nil, trigger_price: 0.0)
    qty = quantity.to_i
    order_type = order_type.to_s.upcase
    transaction_type = transaction_type.to_s.upcase
    product_type = product_type.to_s.upcase

    price = price.to_f > 0 ? price.to_f : instrument.last_price.to_f
    trigger_price = trigger_price.to_f

    # Bank Nifty Trading Disabled Guard:
    if instrument.symbol.include?("BANKNIFTY") || instrument.underlying_symbol == "BANKNIFTY"
      return build_rejected_order(
        account: account, instrument: instrument, order_type: order_type,
        transaction_type: transaction_type, product_type: product_type,
        quantity: qty, price: price, trigger_price: trigger_price,
        reason: "Trading in Bank Nifty and its derivatives is disabled."
      )
    end

    # Strict Day-of-Week Index Schedule Guard (never blocks squaring off an open position):
    target_index = if instrument.underlying_symbol == "SENSEX" || instrument.symbol.to_s.upcase.start_with?("SENSEX")
                     "SENSEX"
                   elsif instrument.underlying_symbol == "NIFTY 50" || instrument.symbol.to_s.upcase.start_with?("NIFTY")
                     "NIFTY 50"
                   end
    if target_index.present? && !TradingHoursService.allowed_to_trade_index?(target_index)
      existing_pos = account.positions.find_by(instrument: instrument, product_type: product_type)
      closing_trade = (transaction_type == "SELL" && existing_pos&.long?) || (transaction_type == "BUY" && existing_pos&.short?)
      unless closing_trade
        return build_rejected_order(
          account: account, instrument: instrument, order_type: order_type,
          transaction_type: transaction_type, product_type: product_type,
          quantity: qty, price: price, trigger_price: trigger_price,
          reason: TradingHoursService.off_day_rejection_reason(target_index)
        )
      end
    end

    # Stop Loss Conflict Guard:
    # If order has SL or is an option with premium <= 5.0 points, prevent invalid negative SL
    if order_type.start_with?("SL")
      if instrument.option? && price <= 5.0
        return build_rejected_order(
          account: account, instrument: instrument, order_type: order_type,
          transaction_type: transaction_type, product_type: product_type,
          quantity: qty, price: price, trigger_price: trigger_price,
          reason: "Conflict in Stop Loss: Strike price / option premium (₹#{price}) is lower than 5-point Stop Loss. Premium must be > ₹5.00."
        )
      end

      if trigger_price <= 0
        trigger_price = transaction_type == "BUY" ? (price + 5.0).round(2) : [price - 5.0, 0.05].max.round(2)
      end
    end

    # Create order in database
    order = account.orders.create!(
      instrument: instrument,
      order_type: order_type,
      transaction_type: transaction_type,
      product_type: product_type,
      quantity: qty,
      price: price,
      trigger_price: trigger_price,
      status: "PENDING"
    )

    # Check if order can execute immediately
    if order_type == "MARKET"
      execute_order!(order: order, execution_price: instrument.last_price)
    elsif order_type == "LIMIT"
      if transaction_type == "BUY" && price >= instrument.last_price
        execute_order!(order: order, execution_price: instrument.last_price)
      elsif transaction_type == "SELL" && price <= instrument.last_price
        execute_order!(order: order, execution_price: instrument.last_price)
      end
    end

    order.reload
  end

  def self.execute_order!(order: nil, account: nil, instrument: nil, order_type: "MARKET", transaction_type: "BUY", product_type: "MIS", quantity: 0, price: 0.0, execution_price: nil)
    # If called without an existing order record, create one first
    if order.nil?
      order = account.orders.create!(
        instrument: instrument,
        order_type: order_type.to_s.upcase,
        transaction_type: transaction_type.to_s.upcase,
        product_type: product_type.to_s.upcase,
        quantity: quantity.to_i,
        price: price.to_f,
        status: "PENDING"
      )
    end

    account ||= order.account
    instrument ||= order.instrument
    exec_price = (execution_price || order.price || instrument.last_price).to_f.round(2)
    exec_price = instrument.last_price if exec_price <= 0

    Account.transaction do
      order_val = (order.quantity * exec_price).round(2)
      margin_needed = order.product_type == "MIS" ? (order_val * 0.20).round(2) : order_val

      # Margin check for BUY
      if order.buy? && account.available_margin < margin_needed
        order.update!(
          status: "REJECTED",
          rejection_reason: "Insufficient margin. Required: ₹#{margin_needed}, Available: ₹#{account.available_margin}"
        )
        return order
      end

      # 1. Update Positions for MIS / Derivatives / Equity Intraday
      pos = account.positions.find_or_initialize_by(
        instrument: instrument,
        product_type: order.product_type
      )

      curr_qty = pos.quantity || 0
      trade_qty = order.quantity

      if order.buy?
        if curr_qty == 0
          # Opening a fresh long position
          pos.quantity = trade_qty
          pos.buy_quantity = trade_qty
          pos.average_buy_price = exec_price
          pos.sell_quantity = 0
          pos.average_sell_price = 0.0
          pos.realized_pnl = 0.0
        elsif curr_qty > 0
          # Adding to existing long position (Averaging up/down)
          prev_buy_qty = pos.quantity
          prev_avg_buy = pos.average_buy_price.to_f
          total_cost = (prev_buy_qty * prev_avg_buy) + (trade_qty * exec_price)
          pos.quantity = curr_qty + trade_qty
          pos.buy_quantity = pos.quantity
          pos.average_buy_price = (total_cost / pos.quantity).round(2)
        else
          # Covering short position (Buying back)
          closed_qty = [curr_qty.abs, trade_qty].min
          pnl = ((pos.average_sell_price - exec_price) * closed_qty).round(2)
          pos.realized_pnl += pnl
          account.realized_pnl += pnl
          account.cash_balance += pnl

          pos.quantity = curr_qty + trade_qty
          if pos.quantity == 0
            # Fully squared off
            pos.buy_quantity = pos.sell_quantity
            pos.average_buy_price = exec_price
          elsif pos.quantity > 0
            # Flipped from short to net long
            pos.buy_quantity = pos.quantity
            pos.average_buy_price = exec_price
            pos.sell_quantity = 0
            pos.average_sell_price = 0.0
          else
            # Still partially short: average_sell_price stays the same for remaining short contracts
            pos.sell_quantity = pos.quantity.abs
          end
        end
      else # SELL
        if curr_qty == 0
          # Opening a fresh short position
          pos.quantity = -trade_qty
          pos.sell_quantity = trade_qty
          pos.average_sell_price = exec_price
          pos.buy_quantity = 0
          pos.average_buy_price = 0.0
          pos.realized_pnl = 0.0
        elsif curr_qty < 0
          # Adding to existing short position
          prev_sell_qty = pos.quantity.abs
          prev_avg_sell = pos.average_sell_price.to_f
          total_cost = (prev_sell_qty * prev_avg_sell) + (trade_qty * exec_price)
          pos.quantity = curr_qty - trade_qty
          pos.sell_quantity = pos.quantity.abs
          pos.average_sell_price = (total_cost / pos.quantity.abs).round(2)
        else
          # Selling out of long position (Squaring off / Selling)
          closed_qty = [curr_qty, trade_qty].min
          pnl = ((exec_price - pos.average_buy_price) * closed_qty).round(2)
          pos.realized_pnl += pnl
          account.realized_pnl += pnl
          account.cash_balance += pnl

          pos.quantity = curr_qty - trade_qty
          if pos.quantity == 0
            # Fully squared off
            pos.sell_quantity = pos.buy_quantity
            pos.average_sell_price = exec_price
          elsif pos.quantity < 0
            # Flipped from long to net short
            pos.sell_quantity = pos.quantity.abs
            pos.average_sell_price = exec_price
            pos.buy_quantity = 0
            pos.average_buy_price = 0.0
          else
            # Still partially long: average_buy_price stays the same for remaining long contracts
            pos.buy_quantity = pos.quantity
          end
        end
      end

      pos.save!

      # 2. Update Holdings if Delivery (CNC) on Equities
      if order.product_type == "CNC" && instrument.equity?
        holding = account.holdings.find_or_initialize_by(instrument: instrument)
        if order.buy?
          total_val = (holding.quantity * holding.average_price) + (order.quantity * exec_price)
          holding.quantity += order.quantity
          holding.average_price = (total_val / holding.quantity).round(2)
          holding.save!
        else
          holding.quantity = [holding.quantity - order.quantity, 0].max
          holding.quantity.zero? ? holding.destroy : holding.save!
        end
      end

      # 3. Mark order executed
      order.update!(
        status: "EXECUTED",
        average_price: exec_price,
        executed_at: Time.current
      )

      account.save!
    end

    order
  end

  def self.cancel_order!(order)
    return false unless order.pending?

    order.update!(status: "CANCELLED")
  end

  def self.square_off_position!(position)
    return false unless position.open?

    opp_type = position.long? ? "SELL" : "BUY"
    place_order!(
      account: position.account,
      instrument: position.instrument,
      order_type: "MARKET",
      transaction_type: opp_type,
      product_type: position.product_type,
      quantity: position.quantity.abs
    )
  end

  def self.square_off_all_positions!(account)
    account.positions.select(&:open?).each do |pos|
      square_off_position!(pos)
    end
  end

  def self.check_pending_orders!
    Order.pending.find_each do |order|
      ltp = order.instrument.last_price

      if order.order_type == "LIMIT"
        if order.buy? && ltp <= order.price
          execute_order!(order: order, execution_price: ltp)
        elsif order.sell? && ltp >= order.price
          execute_order!(order: order, execution_price: ltp)
        end
      elsif order.order_type.start_with?("SL")
        if order.buy? && ltp >= order.trigger_price
          execute_order!(order: order, execution_price: ltp)
        elsif order.sell? && ltp <= order.trigger_price
          execute_order!(order: order, execution_price: ltp)
        end
      end
    end
  end

  def self.build_rejected_order(account:, instrument:, order_type:, transaction_type:, product_type:, quantity:, price:, trigger_price:, reason:)
    order = account.orders.build(
      instrument: instrument,
      order_id: "ORD-#{Time.current.strftime('%Y%m%d')}-#{SecureRandom.hex(4).upcase}",
      order_type: order_type,
      transaction_type: transaction_type,
      product_type: product_type,
      quantity: quantity,
      price: price,
      trigger_price: trigger_price,
      status: "REJECTED",
      rejection_reason: reason
    )
    order.save(validate: false)
    order
  end
  private_class_method :build_rejected_order
end

