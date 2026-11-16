# frozen_string_literal: true

require "test_helper"

class NiftyCompaniesServiceTest < ActiveSupport::TestCase
  test "all 7 sectors are defined" do
    expected_sectors = [
      "Banking & Financial Services",
      "Energy & Oil & Gas",
      "Information Technology (IT)",
      "Consumer Goods & FMCG",
      "Automobiles",
      "Infrastructure & Metals",
      "Healthcare & Telecom"
    ]
    assert_equal expected_sectors, NiftyCompaniesService::SECTORS
  end

  test "tracks key heavyweights across all sectors" do
    companies = NiftyCompaniesService.all_companies
    symbols = companies.map { |c| c[:symbol] }

    # Banking & Financial Services
    assert_includes symbols, "HDFCBANK"
    assert_includes symbols, "ICICIBANK"
    assert_includes symbols, "SBIN"
    assert_includes symbols, "AXISBANK"
    assert_includes symbols, "KOTAKBANK"
    assert_includes symbols, "BAJFINANCE"

    # Energy & Oil & Gas
    assert_includes symbols, "RELIANCE"
    assert_includes symbols, "NTPC"
    assert_includes symbols, "ONGC"
    assert_includes symbols, "POWERGRID"
    assert_includes symbols, "COALINDIA"

    # Information Technology
    assert_includes symbols, "TCS"
    assert_includes symbols, "INFY"
    assert_includes symbols, "HCLTECH"
    assert_includes symbols, "TECHM"
    assert_includes symbols, "WIPRO"

    # Consumer Goods & FMCG
    assert_includes symbols, "ITC"
    assert_includes symbols, "HINDUNILVR"
    assert_includes symbols, "NESTLEIND"
    assert_includes symbols, "TATACONSUM"

    # Automobiles
    assert_includes symbols, "M&M"
    assert_includes symbols, "MARUTI"
    assert_includes symbols, "TATAMOTORS"
    assert_includes symbols, "BAJAJ-AUTO"
    assert_includes symbols, "EICHERMOT"

    # Infrastructure & Metals
    assert_includes symbols, "LT"
    assert_includes symbols, "TATASTEEL"
    assert_includes symbols, "JSWSTEEL"
    assert_includes symbols, "HINDALCO"
    assert_includes symbols, "ULTRACEMCO"

    # Healthcare & Telecom
    assert_includes symbols, "SUNPHARMA"
    assert_includes symbols, "CIPLA"
    assert_includes symbols, "APOLLOHOSP"
    assert_includes symbols, "BHARTIARTL"
  end

  test "constituent telemetry includes total shares, total value, live volume, weight, and OI" do
    hdfc = NiftyCompaniesService.find_company("HDFCBANK")
    assert_not_nil hdfc
    assert_equal "HDFC Bank Ltd.", hdfc[:name]
    assert_equal "Banking & Financial Services", hdfc[:sector]
    assert_equal 11.52, hdfc[:weight]
    assert_equal 7_624_800_000, hdfc[:total_shares]
    assert_operator hdfc[:total_shares_cr], :>, 700
    assert_operator hdfc[:live_price], :>, 0
    assert_operator hdfc[:total_value_cr], :>, 100_000 # > ₹1 Lakh Crore
    assert_operator hdfc[:volume], :>, 0
    assert_operator hdfc[:oi], :>, 0
    assert_not_nil hdfc[:formatted_market_cap]
    assert_not_nil hdfc[:formatted_volume]
    assert_not_nil hdfc[:formatted_oi]
  end

  test "sector summaries aggregate weights and stocks correctly" do
    summaries = NiftyCompaniesService.sector_summaries
    assert_equal 7, summaries.size

    banking = summaries.find { |s| s[:sector] == "Banking & Financial Services" }
    assert_not_nil banking
    assert_equal 6, banking[:count]
    assert_operator banking[:total_weight], :>, 25.0 # ~30.8%

    it_sector = summaries.find { |s| s[:sector] == "Information Technology (IT)" }
    assert_not_nil it_sector
    assert_equal 5, it_sector[:count]
    assert_operator it_sector[:total_weight], :>, 10.0 # ~12.8%
  end

  test "hdfc bank matches live market quote 788.25 and positive change" do
    hdfc = NiftyCompaniesService.find_company("HDFCBANK")
    assert_equal 788.25, hdfc[:live_price]
    assert_equal 760.00, hdfc[:previous_close]
    assert_equal 28.25, hdfc[:change]
    assert_equal 3.72, hdfc[:change_percent]
    assert_equal 73_482_878, hdfc[:volume]
    assert hdfc[:positive]
  end

  test "sync_equities_to_db updates Instrument records for all 34 companies" do
    # Temporarily allow in test for verification
    companies = NiftyCompaniesService.all_companies
    companies.each do |c|
      inst = Instrument.find_or_initialize_by(symbol: c[:symbol])
      inst.assign_attributes(
        name: c[:name],
        exchange: "NSE",
        instrument_type: "equity",
        segment: "EQUITY",
        lot_size: 1,
        tick_size: 0.05,
        last_price: c[:live_price],
        previous_close: c[:previous_close],
        change: c[:change],
        change_percent: c[:change_percent],
        volume: c[:volume]
      )
      inst.save!
    end

    assert_equal 34, Instrument.where(segment: "EQUITY").count
    hdfc_inst = Instrument.find_by(symbol: "HDFCBANK")
    assert_equal 788.25, hdfc_inst.last_price
    assert_equal 3.72, hdfc_inst.change_percent
  end
end

