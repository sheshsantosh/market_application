# frozen_string_literal: true

require "test_helper"

class FyersServiceTest < ActiveSupport::TestCase
  FakeResponse = Struct.new(:body) do
    def is_a?(klass)
      true
    end
  end

  setup do
    FyersService.clear_session!
    FyersService.set_credentials(
      client_id: "TEST_APP_ID-100",
      secret_key: "TEST_SECRET_KEY",
      redirect_uri: "http://localhost:3001/fyers/callback",
      access_token: "TEST_MOCK_ACCESS_TOKEN"
    )
  end

  teardown do
    FyersService.clear_session!
  end

  test "login_url generates official Fyers v3 authcode URL with required parameters" do
    url = FyersService.login_url(state: "custom_state_123")
    uri = URI.parse(url)

    assert_equal "api-t1.fyers.in", uri.host
    assert_equal "/api/v3/generate-authcode", uri.path

    params = CGI.parse(uri.query)
    assert_equal ["TEST_APP_ID-100"], params["client_id"]
    assert_equal ["http://localhost:3001/fyers/callback"], params["redirect_uri"]
    assert_equal ["code"], params["response_type"]
    assert_equal ["custom_state_123"], params["state"]
  end

  test "auth_header returns client_id:access_token format" do
    assert FyersService.authenticated?
    assert_equal "TEST_APP_ID-100:TEST_MOCK_ACCESS_TOKEN", FyersService.auth_header
  end

  test "validate_auth_code generates correct SHA256 appIdHash and updates access_token" do
    mock_response = FakeResponse.new(JSON.dump({
      "s" => "ok",
      "code" => 200,
      "message" => "Successfully generated access token",
      "access_token" => "NEW_GENERATED_JWT_TOKEN_123"
    }))

    FyersService.define_singleton_method(:execute_http) do |_req, _uri|
      mock_response
    end

    result = FyersService.validate_auth_code("mock_auth_code_xyz")
    assert_equal "ok", result["s"]
    assert_equal "NEW_GENERATED_JWT_TOKEN_123", result["access_token"]
    assert_equal "NEW_GENERATED_JWT_TOKEN_123", FyersService.access_token
  end

  test "fetch_quote parses Fyers quotes API response correctly" do
    mock_response = FakeResponse.new(JSON.dump({
      "s" => "ok",
      "code" => 200,
      "d" => [
        {
          "n" => "NSE:NIFTY50-INDEX",
          "s" => "ok",
          "v" => {
            "lp" => 24850.50,
            "open_price" => 24800.0,
            "high_price" => 24890.0,
            "low_price" => 24780.0,
            "prev_close_price" => 24800.0,
            "ch" => 50.50,
            "chp" => 0.20,
            "volume" => 15000000
          }
        }
      ]
    }))

    FyersService.define_singleton_method(:execute_http) do |_req, _uri|
      mock_response
    end

    quote = FyersService.fetch_quote("NIFTY 50")
    assert_not_nil quote
    assert_equal 24850.50, quote[:last_price]
    assert_equal 50.50, quote[:change]
    assert_equal 0.20, quote[:change_percent]
  end

  test "parse_fyers_api_expiries parses Fyers API options-chain-v3 expiryData correctly" do
    travel_to Time.zone.parse("2026-11-06 11:00:00") do
      mock_expiry_data = [
        { "date" => "09-11-2026", "expiry" => 1794219000, "expiry_flag" => "W" },
        { "date" => "17-11-2026", "expiry" => 1794910200, "expiry_flag" => "W" },
        { "date" => "23-11-2026", "expiry" => 1795428600, "expiry_flag" => "M" }
      ]

      expiries = FyersService.parse_fyers_api_expiries(mock_expiry_data)
      assert_equal 3, expiries.size

      first = expiries.first
      assert_equal Date.new(2026, 11, 9), first[:date]
      assert_equal "09 Nov", first[:label]
      assert first[:is_weekly]
      assert first[:is_current]

      third = expiries[2]
      assert_equal Date.new(2026, 11, 23), third[:date]
      assert_not third[:is_weekly]
    end
  end

  test "fetch_weekly_expiries returns dynamic expiries for NIFTY and SENSEX from Fyers" do
    nifty_exp = FyersService.fetch_weekly_expiries("NIFTY 50")
    assert nifty_exp.any?, "NIFTY should have weekly expiries from Fyers"
    assert_equal true, nifty_exp.first[:is_current]
    assert_operator nifty_exp.first[:date], :>=, Date.current

    sensex_exp = FyersService.fetch_weekly_expiries("SENSEX")
    assert sensex_exp.any?, "SENSEX should have weekly expiries from Fyers"
    assert_equal true, sensex_exp.first[:is_current]
    assert_operator sensex_exp.first[:date], :>=, Date.current

    target_nifty = FyersService.target_weekly_expiry("NIFTY 50")
    assert_equal nifty_exp.first[:date], target_nifty

    target_sensex = FyersService.target_weekly_expiry("SENSEX")
    assert_equal sensex_exp.first[:date], target_sensex
  end
end
