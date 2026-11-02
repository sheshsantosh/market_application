class OptionsPricingService
  # Standard normal cumulative distribution function approximation (Abramowitz and Stegun)
  def self.cnd(x)
    a1 = 0.319381530
    a2 = -0.356563782
    a3 = 1.781477937
    a4 = -1.821255978
    a5 = 1.330274429

    l = x.abs
    k = 1.0 / (1.0 + 0.2316419 * l)
    w = 1.0 - 1.0 / Math.sqrt(2 * Math::PI) * Math.exp(-l * l / 2.0) * (a1 * k + a2 * k**2 + a3 * k**3 + a4 * k**4 + a5 * k**5)

    x < 0 ? 1.0 - w : w
  end

  # Calculate realistic IV with skew based on moneyness
  # For Puts, downside skew increases IV as strike drops below spot
  # For Calls, upside smile slightly increases IV as strike rises above spot
  def self.skewed_iv(spot:, strike:, option_type: :ce, base_iv: 0.14)
    s = spot.to_f
    k = strike.to_f
    return base_iv if s <= 0 || k <= 0

    moneyness = (k - s) / s
    skew = if option_type.to_s.downcase.include?("pe") || option_type == :pe || option_type == :put
             moneyness < 0 ? (-moneyness * 1.2) : (moneyness * 0.4)
           else
             moneyness > 0 ? (moneyness * 0.8) : (-moneyness * 0.3)
           end

    (base_iv + skew).clamp(0.08, 0.40).round(4)
  end

  # Calculate Call & Put premium using Black-Scholes model
  # spot: underlying spot price (e.g. 24850.0)
  # strike: strike price (e.g. 24800.0)
  # days_to_expiry: e.g. 3.5 days
  # volatility: e.g. 0.14 (14% annualized volatility)
  # risk_free_rate: e.g. 0.065 (6.5%)
  def self.calculate(spot:, strike:, days_to_expiry: 4.0, volatility: 0.14, risk_free_rate: 0.065, call_iv: nil, put_iv: nil)
    t = [days_to_expiry.to_f / 365.0, 0.001].max
    s = spot.to_f
    k = strike.to_f
    r = risk_free_rate.to_f

    vc = [(call_iv || volatility).to_f, 0.01].max
    vp = [(put_iv || volatility).to_f, 0.01].max

    # Call calculations
    d1_c = (Math.log(s / k) + (r + (vc**2) / 2.0) * t) / (vc * Math.sqrt(t))
    d2_c = d1_c - vc * Math.sqrt(t)
    call_price = (s * cnd(d1_c) - k * Math.exp(-r * t) * cnd(d2_c)).round(2)
    call_delta = cnd(d1_c).round(3)

    # Put calculations
    d1_p = (Math.log(s / k) + (r + (vp**2) / 2.0) * t) / (vp * Math.sqrt(t))
    d2_p = d1_p - vp * Math.sqrt(t)
    put_price = (k * Math.exp(-r * t) * cnd(-d2_p) - s * cnd(-d1_p)).round(2)
    put_delta = (cnd(d1_p) - 1.0).round(3)

    # Floor at intrinsic value or minimum 0.50 tick
    call_intrinsic = [s - k, 0.0].max
    put_intrinsic  = [k - s, 0.0].max

    call_price = [call_price, call_intrinsic, 0.50].max.round(2)
    put_price  = [put_price, put_intrinsic, 0.50].max.round(2)

    # Theta calculation (1-day decay in Rs/points)
    pdf_d1 = (1.0 / Math.sqrt(2 * Math::PI)) * Math.exp(-(d1_c**2) / 2.0)
    term1 = -(s * pdf_d1 * vc) / (2.0 * Math.sqrt(t))
    call_theta_annual = term1 - (r * k * Math.exp(-r * t) * cnd(d2_c))
    put_theta_annual  = term1 + (r * k * Math.exp(-r * t) * cnd(-d2_p))

    call_theta = (call_theta_annual / 365.0).round(2)
    put_theta  = (put_theta_annual / 365.0).round(2)

    # Gamma calculation (rate of change of Delta per 1-point move in spot)
    gamma = (pdf_d1 / (s * vc * Math.sqrt(t))).round(5)

    {
      call_price: call_price,
      put_price: put_price,
      call_delta: call_delta,
      put_delta: put_delta,
      gamma: gamma,
      call_theta: call_theta,
      put_theta: put_theta,
      call_iv: (vc * 100.0).round(2),
      put_iv: (vp * 100.0).round(2),
      d1: d1_c,
      d2: d2_c
    }
  rescue StandardError => e
    {
      call_price: [spot.to_f - strike.to_f, 10.0].max.round(2),
      put_price: [strike.to_f - spot.to_f, 10.0].max.round(2),
      call_delta: 0.5,
      put_delta: -0.5,
      gamma: 0.0025,
      call_theta: -12.5,
      put_theta: -12.5,
      call_iv: 14.0,
      put_iv: 14.0
    }
  end
end

