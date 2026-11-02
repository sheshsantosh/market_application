class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :set_global_indices

  helper_method :current_user, :current_account

  def current_user
    resume_session
    Current.user
  end

  def current_account
    resume_session
    @current_account ||= if params[:account_id].present?
                           Account.find_by(id: params[:account_id]) || current_user&.trading_account || Account.default_account
                         else
                           current_user&.trading_account || Account.default_account
                         end
  end

  private

  def set_global_indices
    @nifty = Instrument.find_by(symbol: "NIFTY 50")
    @sensex = Instrument.find_by(symbol: "SENSEX")
    @vix = Instrument.find_by(symbol: "INDIA VIX")
  end
end
