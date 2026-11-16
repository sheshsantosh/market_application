# frozen_string_literal: true

class FyersController < ApplicationController
  allow_unauthenticated_access only: [:login, :callback, :status]
  skip_before_action :verify_authenticity_token, only: [:callback]

  # GET /fyers/login
  # Redirects to FYERS login page to generate auth code
  def login
    session[:fyers_oauth_state] = SecureRandom.hex(12)
    redirect_to FyersService.login_url(state: session[:fyers_oauth_state]), allow_other_host: true
  end

  # GET /fyers/callback
  # Handles OAuth redirect from FYERS carrying auth_code and state
  def callback
    auth_code = params[:auth_code] || params[:code]
    state = params[:state]

    if auth_code.blank?
      redirect_to root_path, alert: "FYERS login failed or was cancelled (No auth_code received)."
      return
    end

    result = FyersService.validate_auth_code(auth_code)

    if result["s"] == "ok" && result["access_token"].present?
      # Immediately trigger live market sync using Fyers credentials
      MarketDataService.update_live_market!("NIFTY 50") rescue nil
      redirect_to root_path, notice: "🎉 FYERS API v3 connected successfully! Real-time live feed activated."
    else
      err_msg = result["message"] || "Failed to validate auth code with FYERS."
      redirect_to root_path, alert: "FYERS Authentication Error: #{err_msg}"
    end
  end

  # POST /fyers/configure
  # Updates Client ID, Secret Key, Redirect URI, or manual Access Token
  def configure
    client_id = params[:client_id].to_s.strip
    secret_key = params[:secret_key].to_s.strip
    redirect_uri = params[:redirect_uri].to_s.strip
    access_token = params[:access_token].to_s.strip

    FyersService.set_credentials(
      client_id: client_id.presence,
      secret_key: secret_key.presence,
      redirect_uri: redirect_uri.presence,
      access_token: access_token.presence
    )

    if access_token.present?
      # Verify if manually pasted token is working
      profile = FyersService.fetch_profile
      if profile && profile["s"] == "ok"
        redirect_back fallback_location: root_path, notice: "FYERS Access Token validated and connected! Live data active."
      else
        redirect_back fallback_location: root_path, notice: "FYERS credentials saved! Token saved for session."
      end
    else
      redirect_back fallback_location: root_path, notice: "FYERS API configuration saved. Click 'Connect FYERS' to log in."
    end
  end

  # POST /fyers/disconnect
  def disconnect
    FyersService.clear_session!
    redirect_back fallback_location: root_path, notice: "FYERS API disconnected. Market feed reverted to public backup stream."
  end

  # GET /fyers/status
  def status
    render json: {
      authenticated: FyersService.authenticated?,
      client_id: FyersService.client_id,
      redirect_uri: FyersService.redirect_uri,
      has_access_token: FyersService.access_token.present?
    }
  end
end
