Rails.application.routes.draw do
  resource :session, only: %i[ new create destroy ]
  resource :registration, only: %i[ new create ]
  resources :passwords, param: :token
  root "trading_terminal#index"

  get "option_chain", to: "trading_terminal#option_chain"

  resources :instruments, only: [:show] do
    member do
      get :candles
      get :depth
    end
  end

  resources :orders, only: [:create] do
    member do
      post :cancel
    end
  end

  resources :positions, only: [] do
    member do
      post :square_off
    end
    collection do
      post :square_off_all
    end
  end

  resource :account, only: [:show] do
    post :reset
  end

  post "scalper/toggle", to: "scalper#toggle", as: :toggle_scalper
  post "scalper/set_underlying", to: "scalper#set_underlying", as: :set_scalper_underlying
  post "scalper/set_strategy_mode", to: "scalper#set_strategy_mode", as: :set_scalper_strategy_mode
  post "scalper/enter", to: "scalper#enter", as: :enter_scalper
  post "scalper/square_off", to: "scalper#square_off", as: :square_off_scalper
  post "scalper/reset", to: "scalper#reset", as: :reset_scalper
  get "scalper/zone_analysis", to: "scalper#zone_analysis", as: :scalper_zone_analysis
  get "scalper/gamma_analysis", to: "scalper#gamma_analysis", as: :scalper_gamma_analysis

  post "market/tick", to: "market_simulation#tick"
  get "market/live_feed", to: "market_simulation#live_feed"
  get "notifications/live_news", to: "trading_terminal#notifications_live", as: :notifications_live

  # FYERS API v3 OAuth & Market Data routes
  get "fyers/login", to: "fyers#login", as: :fyers_login
  get "fyers/callback", to: "fyers#callback", as: :fyers_callback
  post "fyers/configure", to: "fyers#configure", as: :fyers_configure
  post "fyers/disconnect", to: "fyers#disconnect", as: :fyers_disconnect
  get "fyers/status", to: "fyers#status", as: :fyers_status

  get "up" => "rails/health#show", as: :rails_health_check
end
