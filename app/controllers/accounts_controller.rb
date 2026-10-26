class AccountsController < ApplicationController
  def show
    account = current_account
    render json: {
      account_number: account.account_number,
      cash_balance: account.cash_balance,
      available_margin: account.available_margin,
      used_margin: account.used_margin,
      unrealized_pnl: account.unrealized_pnl,
      realized_pnl: account.realized_pnl,
      total_equity: account.total_equity
    }
  end

  def reset
    account = current_account
    account.reset_funds!
    redirect_back fallback_location: root_path, notice: "Paper trading wallet reset to ₹10,00,000. All orders and positions cleared."
  end
end
