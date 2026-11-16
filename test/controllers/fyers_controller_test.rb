# frozen_string_literal: true

require "test_helper"

class FyersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(
      email_address: "fyers_test_#{SecureRandom.hex(4)}@example.com",
      password: "password123",
      password_confirmation: "password123"
    )
    post session_path, params: { email_address: @user.email_address, password: "password123" }
  end

  teardown do
    FyersService.clear_session!
  end

  test "GET /fyers/login redirects to Fyers generate-authcode URL" do
    get fyers_login_path
    assert_response :redirect

    location = response.headers["Location"]
    assert_includes location, "api-t1.fyers.in/api/v3/generate-authcode"
    assert_includes location, "response_type=code"
  end

  test "GET /fyers/status returns authentication json" do
    get fyers_status_path
    assert_response :success

    json = JSON.parse(response.body)
    assert json.key?("authenticated")
    assert json.key?("client_id")
    assert json.key?("redirect_uri")
  end

  test "POST /fyers/configure updates credentials" do
    post fyers_configure_path, params: {
      client_id: "SPNEWAPP-100",
      secret_key: "NEWSECRET123",
      redirect_uri: "http://localhost:3001/fyers/callback",
      access_token: "MOCK_NEW_TOKEN_XYZ"
    }
    assert_response :redirect

    assert_equal "SPNEWAPP-100", FyersService.client_id
    assert_equal "NEWSECRET123", FyersService.secret_key
    assert_equal "http://localhost:3001/fyers/callback", FyersService.redirect_uri
    assert_equal "MOCK_NEW_TOKEN_XYZ", FyersService.access_token
  end
end
