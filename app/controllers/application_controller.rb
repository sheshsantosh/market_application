class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :set_global_indices

  helper_method :current_user, :current_account

  def current_user
    Current.user
  end

  def current_account
    @current_account ||= (current_user&.trading_account || Account.default_account)
  end

  private

  def set_global_indices
    @nifty = Instrument.find_by(symbol: "NIFTY 50")
    @sensex = Instrument.find_by(symbol: "SENSEX")
    @banknifty = Instrument.find_by(symbol: "BANKNIFTY")
    @gold_mcx = Instrument.find_by(symbol: "GOLD") || Instrument.find_by(symbol: "GOLDM")
  end
end
