# frozen_string_literal: true

require "net/http"
require "json"
require "uri"

# NiftyCompaniesService provides real-time constituent telemetry, sector categorization,
# total outstanding shares, market capitalization value, live volume, index weight,
# and live derivative Open Interest (OI) for NIFTY 50 top heavyweights and key stocks.
class NiftyCompaniesService
  CACHE_KEY = "nifty_50_companies_telemetry_v1"
  CACHE_TTL = 5.seconds

  SECTORS = [
    "Banking & Financial Services",
    "Energy & Oil & Gas",
    "Information Technology (IT)",
    "Consumer Goods & FMCG",
    "Automobiles",
    "Infrastructure & Metals",
    "Healthcare & Telecom"
  ].freeze

  COMPANIES = {
    # 1. Banking & Financial Services
    "HDFCBANK" => {
      name: "HDFC Bank Ltd.",
      symbol: "HDFCBANK",
      sector: "Banking & Financial Services",
      weight: 11.52,
      total_shares: 7_624_800_000,
      base_price: 788.25,
      base_prev_close: 760.00,
      base_volume: 73_482_878,
      base_oi: 306_995,
      fyers_symbol: "NSE:HDFCBANK-EQ",
      slug: "hdfc-bank-ltd"
    },
    "ICICIBANK" => {
      name: "ICICI Bank Ltd.",
      symbol: "ICICIBANK",
      sector: "Banking & Financial Services",
      weight: 7.84,
      total_shares: 7_054_000_000,
      base_price: 1571.20,
      base_prev_close: 1500.00,
      base_volume: 40_383_259,
      base_oi: 218_450,
      fyers_symbol: "NSE:ICICIBANK-EQ",
      slug: "icici-bank-ltd"
    },
    "SBIN" => {
      name: "State Bank of India (SBI)",
      symbol: "SBIN",
      sector: "Banking & Financial Services",
      weight: 3.12,
      total_shares: 8_924_000_000,
      base_price: 1018.50,
      base_prev_close: 1006.40,
      base_volume: 15_801_292,
      base_oi: 185_600,
      fyers_symbol: "NSE:SBIN-EQ",
      slug: "state-bank-of-india"
    },
    "AXISBANK" => {
      name: "Axis Bank Ltd.",
      symbol: "AXISBANK",
      sector: "Banking & Financial Services",
      weight: 3.28,
      total_shares: 3_098_000_000,
      base_price: 1322.90,
      base_prev_close: 1280.00,
      base_volume: 9_103_753,
      base_oi: 142_300,
      fyers_symbol: "NSE:AXISBANK-EQ",
      slug: "axis-bank-ltd"
    },
    "KOTAKBANK" => {
      name: "Kotak Mahindra Bank Ltd.",
      symbol: "KOTAKBANK",
      sector: "Banking & Financial Services",
      weight: 2.76,
      total_shares: 1_988_000_000,
      base_price: 480.00,
      base_prev_close: 467.00,
      base_volume: 24_341_330,
      base_oi: 98_750,
      fyers_symbol: "NSE:KOTAKBANK-EQ",
      slug: "kotak-mahindra-bank-ltd"
    },
    "BAJFINANCE" => {
      name: "Bajaj Finance Ltd.",
      symbol: "BAJFINANCE",
      sector: "Banking & Financial Services",
      weight: 2.34,
      total_shares: 619_000_000,
      base_price: 1087.75,
      base_prev_close: 1070.00,
      base_volume: 9_053_404,
      base_oi: 64_200,
      fyers_symbol: "NSE:BAJFINANCE-EQ",
      slug: "bajaj-finance-ltd"
    },

    # 2. Energy & Oil & Gas
    "RELIANCE" => {
      name: "Reliance Industries Ltd.",
      symbol: "RELIANCE",
      sector: "Energy & Oil & Gas",
      weight: 8.85,
      total_shares: 13_532_000_000,
      base_price: 1320.00,
      base_prev_close: 1313.40,
      base_volume: 22_768_301,
      base_oi: 386_269,
      fyers_symbol: "NSE:RELIANCE-EQ",
      slug: "reliance-industries-ltd"
    },
    "NTPC" => {
      name: "NTPC Ltd.",
      symbol: "NTPC",
      sector: "Energy & Oil & Gas",
      weight: 1.62,
      total_shares: 9_696_000_000,
      base_price: 323.45,
      base_prev_close: 313.70,
      base_volume: 12_414_392,
      base_oi: 175_000,
      fyers_symbol: "NSE:NTPC-EQ",
      slug: "ntpc-ltd"
    },
    "ONGC" => {
      name: "Oil & Natural Gas Corp (ONGC)",
      symbol: "ONGC",
      sector: "Energy & Oil & Gas",
      weight: 1.18,
      total_shares: 12_580_000_000,
      base_price: 231.76,
      base_prev_close: 230.00,
      base_volume: 27_519_580,
      base_oi: 195_000,
      fyers_symbol: "NSE:ONGC-EQ",
      slug: "oil-natural-gas-corporation-ltd"
    },
    "POWERGRID" => {
      name: "Power Grid Corp of India",
      symbol: "POWERGRID",
      sector: "Energy & Oil & Gas",
      weight: 1.34,
      total_shares: 9_300_000_000,
      base_price: 259.90,
      base_prev_close: 258.15,
      base_volume: 18_076_819,
      base_oi: 112_000,
      fyers_symbol: "NSE:POWERGRID-EQ",
      slug: "power-grid-corporation-of-india-ltd"
    },
    "COALINDIA" => {
      name: "Coal India Ltd.",
      symbol: "COALINDIA",
      sector: "Energy & Oil & Gas",
      weight: 1.08,
      total_shares: 6_162_000_000,
      base_price: 400.00,
      base_prev_close: 394.30,
      base_volume: 5_044_296,
      base_oi: 104_000,
      fyers_symbol: "NSE:COALINDIA-EQ",
      slug: "coal-india-ltd"
    },

    # 3. Information Technology (IT)
    "TCS" => {
      name: "Tata Consultancy Services (TCS)",
      symbol: "TCS",
      sector: "Information Technology (IT)",
      weight: 3.82,
      total_shares: 3_618_000_000,
      base_price: 2498.50,
      base_prev_close: 2495.70,
      base_volume: 4_922_308,
      base_oi: 154_000,
      fyers_symbol: "NSE:TCS-EQ",
      slug: "tata-consultancy-services-ltd"
    },
    "INFY" => {
      name: "Infosys Ltd.",
      symbol: "INFY",
      sector: "Information Technology (IT)",
      weight: 5.42,
      total_shares: 4_151_000_000,
      base_price: 1181.40,
      base_prev_close: 1167.40,
      base_volume: 15_301_109,
      base_oi: 776_991,
      fyers_symbol: "NSE:INFY-EQ",
      slug: "infosys-ltd"
    },
    "HCLTECH" => {
      name: "HCL Technologies Ltd.",
      symbol: "HCLTECH",
      sector: "Information Technology (IT)",
      weight: 1.64,
      total_shares: 2_713_000_000,
      base_price: 1440.00,
      base_prev_close: 1430.50,
      base_volume: 4_185_868,
      base_oi: 89_000,
      fyers_symbol: "NSE:HCLTECH-EQ",
      slug: "hcl-technologies-ltd"
    },
    "TECHM" => {
      name: "Tech Mahindra Ltd.",
      symbol: "TECHM",
      sector: "Information Technology (IT)",
      weight: 1.06,
      total_shares: 978_000_000,
      base_price: 1831.00,
      base_prev_close: 1822.70,
      base_volume: 1_996_596,
      base_oi: 67_500,
      fyers_symbol: "NSE:TECHM-EQ",
      slug: "tech-mahindra-ltd"
    },
    "WIPRO" => {
      name: "Wipro Ltd.",
      symbol: "WIPRO",
      sector: "Information Technology (IT)",
      weight: 0.88,
      total_shares: 5_226_000_000,
      base_price: 198.00,
      base_prev_close: 198.40,
      base_volume: 14_698_313,
      base_oi: 118_000,
      fyers_symbol: "NSE:WIPRO-EQ",
      slug: "wipro-ltd"
    },

    # 4. Consumer Goods & FMCG
    "ITC" => {
      name: "ITC Ltd.",
      symbol: "ITC",
      sector: "Consumer Goods & FMCG",
      weight: 4.02,
      total_shares: 12_498_000_000,
      base_price: 283.15,
      base_prev_close: 278.85,
      base_volume: 17_144_523,
      base_oi: 215_000,
      fyers_symbol: "NSE:ITC-EQ",
      slug: "itc-ltd"
    },
    "HINDUNILVR" => {
      name: "Hindustan Unilever (HUL)",
      symbol: "HINDUNILVR",
      sector: "Consumer Goods & FMCG",
      weight: 2.44,
      total_shares: 2_350_000_000,
      base_price: 1998.40,
      base_prev_close: 1982.00,
      base_volume: 1_058_803,
      base_oi: 86_400,
      fyers_symbol: "NSE:HINDUNILVR-EQ",
      slug: "hindustan-unilever-ltd"
    },
    "NESTLEIND" => {
      name: "Nestle India Ltd.",
      symbol: "NESTLEIND",
      sector: "Consumer Goods & FMCG",
      weight: 0.82,
      total_shares: 964_000_000,
      base_price: 1282.10,
      base_prev_close: 1258.30,
      base_volume: 1_764_575,
      base_oi: 42_000,
      fyers_symbol: "NSE:NESTLEIND-EQ",
      slug: "nestle-india-ltd"
    },
    "TATACONSUM" => {
      name: "Tata Consumer Products",
      symbol: "TATACONSUM",
      sector: "Consumer Goods & FMCG",
      weight: 0.72,
      total_shares: 953_000_000,
      base_price: 1086.30,
      base_prev_close: 1077.70,
      base_volume: 1_379_102,
      base_oi: 48_000,
      fyers_symbol: "NSE:TATACONSUM-EQ",
      slug: "tata-consumer-products-ltd"
    },

    # 5. Automobiles
    "M&M" => {
      name: "Mahindra & Mahindra (M&M)",
      symbol: "M&M",
      sector: "Automobiles",
      weight: 2.54,
      total_shares: 1_243_000_000,
      base_price: 3287.20,
      base_prev_close: 3127.50,
      base_volume: 8_520_444,
      base_oi: 112_000,
      fyers_symbol: "NSE:M&M-EQ",
      slug: "mahindra-mahindra-ltd"
    },
    "MARUTI" => {
      name: "Maruti Suzuki India",
      symbol: "MARUTI",
      sector: "Automobiles",
      weight: 1.58,
      total_shares: 314_000_000,
      base_price: 12750.00,
      base_prev_close: 12652.00,
      base_volume: 923_719,
      base_oi: 54_000,
      fyers_symbol: "NSE:MARUTI-EQ",
      slug: "maruti-suzuki-india-ltd"
    },
    "TATAMOTORS" => {
      name: "Tata Motors Ltd.",
      symbol: "TATAMOTORS",
      sector: "Automobiles",
      weight: 1.88,
      total_shares: 3_682_000_000,
      base_price: 292.00,
      base_prev_close: 293.70,
      base_volume: 7_506_108,
      base_oi: 178_000,
      fyers_symbol: "NSE:TATAMOTORS-EQ",
      slug: "tata-motors-ltd"
    },
    "BAJAJ-AUTO" => {
      name: "Bajaj Auto Ltd.",
      symbol: "BAJAJ-AUTO",
      sector: "Automobiles",
      weight: 1.12,
      total_shares: 277_000_000,
      base_price: 10900.00,
      base_prev_close: 10758.00,
      base_volume: 582_120,
      base_oi: 38_000,
      fyers_symbol: "NSE:BAJAJ-AUTO-EQ",
      slug: "bajaj-auto-ltd"
    },
    "EICHERMOT" => {
      name: "Eicher Motors Ltd.",
      symbol: "EICHERMOT",
      sector: "Automobiles",
      weight: 0.84,
      total_shares: 274_000_000,
      base_price: 7669.50,
      base_prev_close: 7713.00,
      base_volume: 400_115,
      base_oi: 34_000,
      fyers_symbol: "NSE:EICHERMOT-EQ",
      slug: "eicher-motors-ltd"
    },

    # 6. Infrastructure & Metals
    "LT" => {
      name: "Larsen & Toubro (L&T)",
      symbol: "LT",
      sector: "Infrastructure & Metals",
      weight: 4.18,
      total_shares: 1_375_000_000,
      base_price: 4117.70,
      base_prev_close: 4050.00,
      base_volume: 3_396_323,
      base_oi: 124_000,
      fyers_symbol: "NSE:LT-EQ",
      slug: "larsen-toubro-ltd"
    },
    "TATASTEEL" => {
      name: "Tata Steel Ltd.",
      symbol: "TATASTEEL",
      sector: "Infrastructure & Metals",
      weight: 1.38,
      total_shares: 12_483_000_000,
      base_price: 186.30,
      base_prev_close: 182.00,
      base_volume: 33_990_807,
      base_oi: 285_000,
      fyers_symbol: "NSE:TATASTEEL-EQ",
      slug: "tata-steel-ltd"
    },
    "JSWSTEEL" => {
      name: "JSW Steel Ltd.",
      symbol: "JSWSTEEL",
      sector: "Infrastructure & Metals",
      weight: 1.04,
      total_shares: 2_445_000_000,
      base_price: 1357.10,
      base_prev_close: 1355.60,
      base_volume: 2_985_592,
      base_oi: 78_000,
      fyers_symbol: "NSE:JSWSTEEL-EQ",
      slug: "jsw-steel-ltd"
    },
    "HINDALCO" => {
      name: "Hindalco Industries",
      symbol: "HINDALCO",
      sector: "Infrastructure & Metals",
      weight: 1.10,
      total_shares: 2_220_000_000,
      base_price: 958.40,
      base_prev_close: 937.85,
      base_volume: 13_374_061,
      base_oi: 96_000,
      fyers_symbol: "NSE:HINDALCO-EQ",
      slug: "hindalco-industries-ltd"
    },
    "ULTRACEMCO" => {
      name: "UltraTech Cement Ltd.",
      symbol: "ULTRACEMCO",
      sector: "Infrastructure & Metals",
      weight: 1.14,
      total_shares: 288_000_000,
      base_price: 12450.00,
      base_prev_close: 12250.00,
      base_volume: 480_790,
      base_oi: 44_000,
      fyers_symbol: "NSE:ULTRACEMCO-EQ",
      slug: "ultratech-cement-ltd"
    },

    # 7. Healthcare & Telecom
    "SUNPHARMA" => {
      name: "Sun Pharma Industries",
      symbol: "SUNPHARMA",
      sector: "Healthcare & Telecom",
      weight: 1.78,
      total_shares: 2_399_000_000,
      base_price: 1860.00,
      base_prev_close: 1829.00,
      base_volume: 2_348_251,
      base_oi: 82_000,
      fyers_symbol: "NSE:SUNPHARMA-EQ",
      slug: "sun-pharmaceutical-industries-ltd"
    },
    "CIPLA" => {
      name: "Cipla Ltd.",
      symbol: "CIPLA",
      sector: "Healthcare & Telecom",
      weight: 0.82,
      total_shares: 807_000_000,
      base_price: 1411.00,
      base_prev_close: 1404.10,
      base_volume: 1_567_019,
      base_oi: 56_000,
      fyers_symbol: "NSE:CIPLA-EQ",
      slug: "cipla-ltd"
    },
    "APOLLOHOSP" => {
      name: "Apollo Hospitals Enterprise",
      symbol: "APOLLOHOSP",
      sector: "Healthcare & Telecom",
      weight: 0.78,
      total_shares: 144_000_000,
      base_price: 8446.00,
      base_prev_close: 8371.00,
      base_volume: 423_178,
      base_oi: 36_000,
      fyers_symbol: "NSE:APOLLOHOSP-EQ",
      slug: "apollo-hospitals-enterprise-ltd"
    },
    "BHARTIARTL" => {
      name: "Bharti Airtel Ltd.",
      symbol: "BHARTIARTL",
      sector: "Healthcare & Telecom",
      weight: 4.32,
      total_shares: 6_005_000_000,
      base_price: 2107.20,
      base_prev_close: 2056.90,
      base_volume: 17_095_063,
      base_oi: 165_000,
      fyers_symbol: "NSE:BHARTIARTL-EQ",
      slug: "bharti-airtel-ltd"
    }
  }.freeze

  SCRIP_MAP = {
    "TATAMOTORS" => "TMPV"
  }.freeze

  class << self
    # Returns all companies with their live telemetry and calculated values
    def all_companies(force_fetch: false)
      cached = Rails.cache.read(CACHE_KEY) unless force_fetch
      return cached if cached.is_a?(Array) && cached.any?

      data = compute_companies_data(live_fetch: !Rails.env.test?)
      Rails.cache.write(CACHE_KEY, data, expires_in: CACHE_TTL)
      data
    end

    # Returns companies organized by sector
    def companies_by_sector
      all_companies.group_by { |c| c[:sector] }
    end

    # Finds a single company by symbol
    def find_company(symbol)
      return nil if symbol.blank?
      norm = symbol.to_s.upcase.strip
      all_companies.find { |c| c[:symbol] == norm } || all_companies.first
    end

    # Sector summary statistics (total weight, average change, stock count)
    def sector_summaries
      by_sec = companies_by_sector
      SECTORS.map do |sector_name|
        stocks = by_sec[sector_name] || []
        total_wt = stocks.sum { |s| s[:weight].to_f }.round(2)
        avg_chg = stocks.any? ? (stocks.sum { |s| s[:change_percent].to_f } / stocks.size).round(2) : 0.0
        total_val_cr = stocks.sum { |s| s[:total_value_cr].to_f }.round(2)
        total_oi = stocks.sum { |s| s[:oi].to_i }

        {
          sector: sector_name,
          count: stocks.size,
          total_weight: total_wt,
          avg_change: avg_chg,
          total_value_cr: total_val_cr,
          total_oi: total_oi,
          stocks: stocks
        }
      end
    end

    # Refreshes live market data asynchronously or in background
    def refresh_live_telemetry_async!
      Thread.new do
        Rails.application.executor.wrap do
          data = compute_companies_data(live_fetch: true)
          Rails.cache.write(CACHE_KEY, data, expires_in: CACHE_TTL)
          sync_equities_to_db!
        end
      end
    end

    # Live NIFTY 50 Constituent Overall Weighted Movement & Profit/Loss Ratio Summary
    # Evaluates ALL tracked heavyweights dynamically by index weight & live price movement.
    def live_breadth_summary(force_fetch: false, companies: nil)
      companies ||= all_companies(force_fetch: force_fetch && !Rails.env.test?)

      total_weight = companies.sum { |c| c[:weight].to_f }.round(2)
      overall_points = companies.sum { |c| c[:nifty_points_impact].to_f }.round(2)

      weighted_pct_sum = companies.sum { |c| c[:weight].to_f * c[:change_percent].to_f }
      weighted_change_pct = total_weight > 0 ? (weighted_pct_sum / total_weight).round(3) : 0.0

      gainers = companies.select { |c| c[:change_percent].to_f > 0 || (c[:change_percent].to_f == 0 && c[:change].to_f > 0) }
      losers  = companies.select { |c| c[:change_percent].to_f < 0 || (c[:change_percent].to_f == 0 && c[:change].to_f < 0) }

      gaining_weight = gainers.sum { |c| c[:weight].to_f }.round(2)
      losing_weight  = losers.sum { |c| c[:weight].to_f }.round(2)

      profit_loss_ratio = if losing_weight > 0
                            (gaining_weight / losing_weight).round(2)
                          elsif gaining_weight > 0
                            99.0
                          else
                            1.0
                          end

      # Overall Verdict: Net Profit if weighted points > 0 (or zero-point tie broken by gaining weight > losing weight)
      in_profit = overall_points > 0 || (overall_points == 0 && gaining_weight > losing_weight)
      in_loss   = overall_points < 0 || (overall_points == 0 && losing_weight > gaining_weight)

      bias = if in_profit
               "BULLISH_PROFIT"
             elsif in_loss
               "BEARISH_LOSS"
             else
               "FLAT"
             end

      recommended_action = if in_profit
                             "BUY_CALL"
                           elsif in_loss
                             "BUY_PUT"
                           else
                             "WAIT"
                           end

      top_gainers = gainers.sort_by { |c| -c[:nifty_points_impact].to_f }.first(3).map { |c| "#{c[:symbol]} (+#{c[:nifty_points_impact]})" }
      top_losers  = losers.sort_by  { |c| c[:nifty_points_impact].to_f }.first(3).map  { |c| "#{c[:symbol]} (#{c[:nifty_points_impact]})" }

      {
        overall_points_movement: overall_points,
        weighted_change_pct: weighted_change_pct,
        total_weight: total_weight,
        gaining_count: gainers.size,
        losing_count: losers.size,
        flat_count: companies.size - gainers.size - losers.size,
        gaining_weight: gaining_weight,
        losing_weight: losing_weight,
        profit_loss_ratio: profit_loss_ratio,
        in_profit: in_profit,
        in_loss: in_loss,
        bias: bias,
        recommended_action: recommended_action,
        top_gainers: top_gainers,
        top_losers: top_losers,
        live_fetched_at: Time.current.in_time_zone("Asia/Kolkata").strftime("%H:%M:%S IST"),
        summary: "Nifty 50 Overall Weighted Movement: #{overall_points >= 0 ? '+' : ''}#{overall_points} pts (#{bias}) | Profit Wt #{gaining_weight}% vs Loss Wt #{losing_weight}% (#{gainers.size} Adv / #{losers.size} Dec, Ratio #{profit_loss_ratio}x)"
      }
    end

    # Forces an immediate recalculation and cache refresh
    def recalculate!
      data = compute_companies_data(live_fetch: !Rails.env.test?)
      Rails.cache.write(CACHE_KEY, data, expires_in: CACHE_TTL)
      sync_equities_to_db!
      data
    end

    # Synchronizes all 34 Nifty constituent equities into Instrument database
    def sync_equities_to_db!
      return if Rails.env.test?

      companies = all_companies
      ActiveRecord::Base.transaction do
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
            open_price: c[:open_price],
            high_price: c[:high_price],
            low_price: c[:low_price],
            change: c[:change],
            change_percent: c[:change_percent],
            volume: c[:volume],
            open_interest: c[:oi]
          )
          inst.save! if inst.new_record? || inst.changed?
        end
      end
    rescue StandardError => e
      Rails.logger.warn "sync_equities_to_db! error: #{e.message}"
    end

    private

    def compute_companies_data(live_fetch: false)
      # Fetch live quotes if permitted and not in test environment
      live_quotes = if live_fetch && !Rails.env.test?
                      fetch_live_quotes_batch
                    else
                      {}
                    end

      live_nifty = Instrument.find_by(symbol: "NIFTY 50")&.last_price.to_f
      nifty_base = live_nifty > 0 ? live_nifty : 24_536.0

      COMPANIES.map do |sym, meta|
        lq = live_quotes[sym] || {}

        price = (lq[:ltp] || lq[:last_price] || meta[:base_price]).to_f.round(2)
        prev_close = (lq[:close] || lq[:previous_close] || meta[:base_prev_close] || price).to_f.round(2)
        prev_close = price if prev_close <= 0

        chg = if lq[:day_change].present?
                lq[:day_change].to_f.round(2)
              elsif meta[:base_price] && meta[:base_prev_close]
                (meta[:base_price] - meta[:base_prev_close]).round(2)
              else
                (price - prev_close).round(2)
              end

        chg_pct = if lq[:day_change_percent].present?
                    lq[:day_change_percent].to_f.round(2)
                  elsif prev_close > 0
                    ((chg / prev_close) * 100.0).round(2)
                  else
                    0.0
                  end

        vol = (lq[:volume] || meta[:base_volume]).to_i
        oi = (lq[:oi] || meta[:base_oi]).to_i

        shares = meta[:total_shares]
        total_shares_cr = (shares.to_f / 10_000_000.0).round(2) # In Crores

        # Market Cap = Live Price * Total Outstanding Shares
        market_val_rupees = price * shares
        total_val_cr = (market_val_rupees / 10_000_000.0).round(2) # In ₹ Crores

        # Points Impact on Nifty 50 based on live index spot:
        # Impact = (Stock Weight% / 100) * (Stock % Change / 100) * Current Nifty Spot
        nifty_points_impact = ((meta[:weight] / 100.0) * (chg_pct / 100.0) * nifty_base).round(2)

        {
          symbol: sym,
          name: meta[:name],
          sector: meta[:sector],
          weight: meta[:weight],
          total_shares: shares,
          total_shares_cr: total_shares_cr,
          formatted_shares: "#{format_number_in_crores(shares)} Shares",
          live_price: price,
          previous_close: prev_close,
          open_price: (lq[:open] || prev_close).to_f.round(2),
          high_price: (lq[:high] || [price, prev_close].max).to_f.round(2),
          low_price: (lq[:low] || [price, prev_close].min).to_f.round(2),
          change: chg,
          change_percent: chg_pct,
          positive: chg >= 0,
          volume: vol,
          formatted_volume: number_with_delimiters(vol),
          oi: oi,
          formatted_oi: number_with_delimiters(oi),
          total_value_cr: total_val_cr,
          formatted_market_cap: "₹#{number_with_delimiters(sprintf('%.2f', total_val_cr))} Cr",
          nifty_points_impact: nifty_points_impact,
          slug: meta[:slug],
          fyers_symbol: meta[:fyers_symbol]
        }
      end
    end

    # Batch fetches live quotes from FYERS if authenticated, or falls back to public exchange API
    def fetch_live_quotes_batch
      quotes = {}

      # 1. FYERS API v3 (if authenticated and token valid)
      if FyersService.authenticated?
        begin
          fyers_symbols = COMPANIES.values.map { |c| c[:fyers_symbol] }
          # Batch quotes in chunks of 15
          fyers_symbols.each_slice(15) do |slice|
            uri = URI("#{FyersService::DATA_BASE_URL}/quotes?symbols=#{slice.map { |s| URI.encode_www_form_component(s) }.join(',')}")
            req = Net::HTTP::Get.new(uri)
            req["Authorization"] = FyersService.auth_header
            req["Content-Type"] = "application/json"

            res = execute_http_short(req, uri)
            if res.is_a?(Net::HTTPSuccess)
              json = JSON.parse(res.body) rescue nil
              if json && json["s"] == "ok" && json["d"].is_a?(Array)
                json["d"].each do |d|
                  f_sym = d["n"] || d["symbol"]
                  vals = d["v"] || {}
                  comp = COMPANIES.values.find { |c| c[:fyers_symbol] == f_sym }
                  next unless comp

                  ltp = (vals["lp"] || d["lp"]).to_f
                  prev_close = (vals["prev_close_price"] || ltp).to_f
                  vol = (vals["volume"] || 0).to_i
                  oi = (vals["oi"] || comp[:base_oi]).to_i

                  quotes[comp[:symbol]] = {
                    ltp: ltp,
                    previous_close: prev_close,
                    open: (vals["open_price"] || prev_close).to_f,
                    high: (vals["high_price"] || ltp).to_f,
                    low: (vals["low_price"] || ltp).to_f,
                    day_change: (vals["ch"] || (ltp - prev_close)).to_f,
                    day_change_percent: (vals["chp"] || 0.0).to_f,
                    volume: vol,
                    oi: oi
                  }
                end
              end
            elsif res && res.code == "401"
              FyersService.mark_token_invalid!
              break
            end
          end
          return quotes if quotes.any?
        rescue StandardError => e
          Rails.logger.warn "NiftyCompaniesService FYERS quotes batch error: #{e.message}"
        end
      end

      # 2. Public Exchange Cash API Fallback for ALL 34 constituent stocks (fast parallel fetch)
      symbols = COMPANIES.keys
      threads = symbols.map do |sym|
        Thread.new do
          begin
            scrip = SCRIP_MAP[sym] || sym
            encoded = URI.encode_www_form_component(scrip)
            uri = URI("https://groww.in/v1/api/stocks_data/v1/accord_points/exchange/NSE/segment/CASH/latest_prices_ohlc/#{encoded}")
            req = Net::HTTP::Get.new(uri)
            req["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            req["Accept"] = "application/json"

            res = execute_http_short(req, uri, timeout: 2.0)
            if res.is_a?(Net::HTTPSuccess)
              json = JSON.parse(res.body) rescue nil
              if json && json["ltp"].to_f > 0
                ltp = json["ltp"].to_f
                close = (json["close"] || ltp).to_f
                day_chg = (json["dayChange"] || (ltp - close)).to_f.round(2)
                day_pct = (json["dayChangePerc"] || 0.0).to_f.round(2)

                quotes[sym] = {
                  ltp: ltp,
                  close: close,
                  open: (json["open"] || close).to_f,
                  high: (json["high"] || ltp).to_f,
                  low: (json["low"] || ltp).to_f,
                  day_change: day_chg,
                  day_change_percent: day_pct,
                  volume: json["volume"].to_i
                }
              end
            end
          rescue StandardError
            # Individual stock error
          end
        end
      end
      threads.each(&:join)

      quotes
    end

    def execute_http_short(req, uri, timeout: 2.0)
      Net::HTTP.start(uri.hostname, uri.port, use_ssl: (uri.scheme == "https"), open_timeout: timeout, read_timeout: timeout) do |http|
        http.request(req)
      end
    rescue StandardError
      nil
    end

    def number_with_delimiters(num)
      return "0" if num.nil?
      parts = num.to_s.split(".")
      int_part = parts[0]
      # Indian numbering format: e.g. 1,23,45,678
      if int_part.length > 3
        last_three = int_part[-3..-1]
        remaining = int_part[0...-3]
        formatted = remaining.reverse.gsub(/(\d{2})(?=\d)/, '\1,').reverse + "," + last_three
      else
        formatted = int_part
      end
      parts[1] ? "#{formatted}.#{parts[1]}" : formatted
    end

    def format_number_in_crores(num)
      cr = (num.to_f / 10_000_000.0).round(2)
      "#{number_with_delimiters(sprintf('%.2f', cr))} Cr"
    end
  end
end

