import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    this.previousPrices = {}
    this.timer = null
    this.startSimulation()
  }

  disconnect() {
    this.stopSimulation()
  }

  startSimulation() {
    // Poll every 2.5 seconds for realistic live market ticks
    this.timer = setInterval(() => {
      this.fetchTick()
    }, 2500)
  }

  stopSimulation() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
  }

  triggerManualTick() {
    this.fetchTick()
  }

  async fetchTick() {
    if (this.isFetching) return
    this.isFetching = true
    try {
      const csrfToken = document.querySelector('meta[name="csrf-token"]')?.getAttribute("content")
      const ocSpotLtp = document.getElementById("oc-spot-ltp")
      const layoutEl = document.querySelector(".terminal-layout")
      const activeTabEl = document.querySelector(".ws-tab-btn.active")
      const isScalperTab = activeTabEl?.textContent?.includes("Scalper")
      const scalperUnderlying = layoutEl?.dataset?.scalperUnderlyingValue
      const strategyMode = layoutEl?.dataset?.scalperModeValue || "strict_1_2"
      const sym = ocSpotLtp?.dataset.underlying || (isScalperTab && scalperUnderlying ? scalperUnderlying : layoutEl?.dataset.chartSymbolValue) || "NIFTY 50"
      const underlying = sym.includes("SENSEX") ? "SENSEX" : "NIFTY 50"
      const accountId = document.body.dataset.accountId || layoutEl?.dataset.accountId

      const response = await fetch("/market/tick", {
        method: "POST",
        credentials: "same-origin",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": csrfToken || ""
        },
        body: JSON.stringify({ underlying: underlying, strategy_mode: strategyMode, account_id: accountId })
      })

      if (!response.ok) return
      const data = await response.json()
      this.updateMarketState(data)

      // Emit tick event so chart controller updates the active candle
      window.dispatchEvent(new CustomEvent("market:tick", { detail: data }))
    } catch (err) {
      // Ignore network errors during navigation
    } finally {
      this.isFetching = false
    }
  }

  updateMarketState(data) {
    if (!data) return

    // 0. Update Market Session Status Badges
    if (data.trading_window) {
      this.updateTradingWindow(data.trading_window)
    }

    // 1. Update Global Indices Tickers
    if (data.indices) {
      this.updateIndex("nifty", data.indices.nifty)
      this.updateIndex("sensex", data.indices.sensex)
      this.updateIndex("vix", data.indices.vix)

      const vixOcEl = document.getElementById("oc-summary-vix")
      if (vixOcEl && data.indices.vix) {
        const sign = data.indices.vix.change >= 0 ? "+" : ""
        vixOcEl.innerHTML = `${data.indices.vix.price.toFixed(2)} <span style="font-size: 11px; font-weight: 600; color: ${data.indices.vix.change >= 0 ? '#34d399' : '#f87171'};">(${sign}${data.indices.vix.change.toFixed(2)} / ${sign}${data.indices.vix.change_percent.toFixed(2)}%)</span>`
      }
    }

    // 1b. Update Institutional Sentiment & PCR if present
    if (data.institutional_flow) {
      const pcrEl = document.getElementById("oc-summary-pcr")
      if (pcrEl && data.institutional_flow.pcr) {
        pcrEl.textContent = data.institutional_flow.pcr.toFixed(2)
      }

      const fiiEl = document.getElementById("oc-summary-fii")
      if (fiiEl && data.institutional_flow.fii_net !== undefined) {
        const sign = data.institutional_flow.fii_net >= 0 ? "+" : ""
        fiiEl.textContent = `${sign}₹${this.formatNumber(data.institutional_flow.fii_net)} Cr`
        fiiEl.style.color = data.institutional_flow.fii_net >= 0 ? "#34d399" : "#f87171"
      }

      const diiEl = document.getElementById("oc-summary-dii")
      if (diiEl && data.institutional_flow.dii_net !== undefined) {
        const sign = data.institutional_flow.dii_net >= 0 ? "+" : ""
        diiEl.textContent = `${sign}₹${this.formatNumber(data.institutional_flow.dii_net)} Cr`
        diiEl.style.color = data.institutional_flow.dii_net >= 0 ? "#34d399" : "#f87171"
      }
    }

    // 2. Update Top Bar Margin & Account Metrics
    if (data.account) {
      const availEl = document.getElementById("account-avail-margin")
      if (availEl) {
        availEl.textContent = `₹${this.formatNumber(data.account.available_margin)}`
      }

      const pnlEl = document.getElementById("account-total-pnl")
      if (pnlEl) {
        const pnl = data.account.total_pnl
        pnlEl.textContent = `${pnl >= 0 ? '+' : ''}₹${this.formatNumber(pnl)}`
        pnlEl.className = `wallet-value mono ${pnl >= 0 ? 'bull-text' : 'bear-text'}`
      }
    }

    // Option Chain Spot Badge Update
    const ocSpotLtp = document.getElementById("oc-spot-ltp")
    const ocSpotChg = document.getElementById("oc-spot-chg")
    if (ocSpotLtp && ocSpotChg && data.indices) {
      const activeUnderlying = ocSpotLtp.dataset.underlying || "NIFTY 50"
      const targetIdx = activeUnderlying.includes("SENSEX") ? data.indices.sensex : data.indices.nifty
      if (targetIdx) {
        ocSpotLtp.textContent = targetIdx.price.toFixed(2)
        const sign = targetIdx.change >= 0 ? "+" : ""
        ocSpotChg.textContent = `${sign}${targetIdx.change.toFixed(2)} (${sign}${targetIdx.change_percent.toFixed(2)}%)`
        ocSpotChg.classList.remove("bull-text", "bear-text")
        ocSpotChg.classList.add(targetIdx.change >= 0 ? "bull-text" : "bear-text")
      }
    }

    // 3. Update Watchlist Rows & Active Instrument Header
    if (Array.isArray(data.instruments)) {
      data.instruments.forEach(inst => {
        const ltpEl = document.getElementById(`inst-ltp-${inst.id}`)
        const chgEl = document.getElementById(`inst-chg-${inst.id}`)

        if (ltpEl) {
          const prev = this.previousPrices[inst.id]
          if (prev !== undefined && prev !== inst.last_price) {
            this.flashElement(ltpEl, inst.last_price > prev ? "green" : "red")
          }
          ltpEl.textContent = `₹${inst.last_price.toFixed(2)}`
        }

        if (chgEl) {
          const sign = inst.change >= 0 ? "+" : ""
          chgEl.textContent = `${sign}${inst.change.toFixed(2)} (${sign}${inst.change_percent.toFixed(2)}%)`
          chgEl.classList.remove("bull-text", "bear-text")
          chgEl.classList.add(inst.change >= 0 ? "bull-text" : "bear-text")
        }

        this.previousPrices[inst.id] = inst.last_price

        // Active Instrument Header check
        const activeLtp = document.getElementById("active-inst-ltp")
        if (activeLtp && activeLtp.closest(".terminal-layout")?.dataset.chartInstrumentIdValue == inst.id) {
          activeLtp.textContent = inst.last_price.toFixed(2)
          const activeChg = document.getElementById("active-inst-chg")
          if (activeChg) {
            const sign = inst.change >= 0 ? "+" : ""
            activeChg.textContent = `${sign}${inst.change.toFixed(2)} (${sign}${inst.change_percent.toFixed(2)}%)`
            activeChg.className = `active-chg mono ${inst.change >= 0 ? 'bull-text' : 'bear-text'}`
          }

          const highEl = document.getElementById("active-stat-high")
          if (highEl) highEl.textContent = inst.high_price.toFixed(2)
          const lowEl = document.getElementById("active-stat-low")
          if (lowEl) lowEl.textContent = inst.low_price.toFixed(2)
          const volEl = document.getElementById("active-stat-vol")
          if (volEl) volEl.textContent = this.formatNumber(inst.volume)
        }
      })
    }

    // 4. Update Open Positions Real-time MTM P&L
    if (Array.isArray(data.positions)) {
      data.positions.forEach(pos => {
        let ptsEl = document.getElementById(`pos-pts-${pos.id}`)
        let pnlEl = document.getElementById(`pos-pnl-${pos.id}`)
        let pctEl = document.getElementById(`pos-pct-${pos.id}`)
        let ltpEl = document.getElementById(`pos-ltp-${pos.id}`)
        let valEl = document.getElementById(`pos-val-${pos.id}`)
        let buyEl = document.getElementById(`pos-buy-${pos.id}`)
        let sellEl = document.getElementById(`pos-sell-${pos.id}`)
        let trailEl = document.getElementById(`pos-trail-sl-${pos.id}`)
        let tgtEl = document.getElementById(`pos-tgt-${pos.id}`)

        // Fallback: match by data-instrument-id or data-position-id if present
        if (!ltpEl && pos.instrument_id) {
          const row = document.querySelector(`tr[data-instrument-id="${pos.instrument_id}"]`) ||
                      document.querySelector(`tr[data-position-id="${pos.id}"]`)
          if (row) {
            ltpEl = row.querySelector(".pos-ltp-cell")
            ptsEl = row.querySelector(".pos-pts-cell")
            pnlEl = row.querySelector(".pos-pnl-cell")
            pctEl = row.querySelector(".pos-pct-cell")
            valEl = row.querySelector(".pos-val-cell")
            buyEl = row.querySelector(".pos-buy-cell")
            sellEl = row.querySelector(".pos-sell-cell")
            trailEl = row.querySelector(".pos-trail-sl-badge")
            tgtEl = row.querySelector(".pos-tgt-badge")
          }
        }

        if (buyEl && pos.buy_price !== undefined) {
          buyEl.textContent = pos.buy_price > 0 ? `₹${pos.buy_price.toFixed(2)}` : '-'
        }

        if (sellEl && pos.sell_price !== undefined) {
          sellEl.textContent = pos.sell_price > 0 ? `₹${pos.sell_price.toFixed(2)}` : '-'
        }

        if (trailEl && data.scalper && data.scalper.trailing_sl) {
          trailEl.textContent = `🔒 Trail SL: ₹${Number(data.scalper.trailing_sl).toFixed(2)}`
        }

        if (tgtEl && data.scalper && data.scalper.take_profit_target) {
          tgtEl.textContent = `🎯 Tgt: ₹${Number(data.scalper.take_profit_target).toFixed(2)}`
        }

        if (ltpEl) {
          const prevKey = `pos-${pos.id}`
          const prev = this.previousPrices[prevKey]
          if (prev !== undefined && prev !== pos.last_price) {
            this.flashElement(ltpEl, pos.last_price > prev ? "green" : "red")
          }
          this.previousPrices[prevKey] = pos.last_price
          ltpEl.textContent = `₹${pos.last_price.toFixed(2)}`
        }

        if (valEl) valEl.textContent = `₹${this.formatNumber(pos.current_value)}`

        const pts = pos.points !== undefined ? pos.points : 0
        if (ptsEl) {
          const isPtsPos = pts >= 0
          ptsEl.textContent = `${isPtsPos ? '+' : ''}${pts.toFixed(2)} pts`
          ptsEl.className = `pos-pts-cell text-right mono ${isPtsPos ? 'bull-text' : 'bear-text'}`
        }

        if (pnlEl) {
          const isPos = pos.unrealized_pnl >= 0
          pnlEl.textContent = `${isPos ? '+' : ''}₹${this.formatNumber(pos.unrealized_pnl)}`
          pnlEl.className = `pos-pnl-cell text-right mono ${isPos ? 'bull-text' : 'bear-text'}`
        }

        if (pctEl) {
          const isPos = pos.pnl_percentage >= 0
          pctEl.textContent = `${isPos ? '+' : ''}${pos.pnl_percentage.toFixed(2)}%`
          pctEl.className = `pos-pct-cell text-right mono ${isPos ? 'bull-text' : 'bear-text'}`
        }
      })
    }

    // 5. Update Strict 1:2 Scalper Algo metrics in real time
    if (data.scalper) {
      this.updateScalper(data.scalper)
    }
  }

  updateScalper(sc) {
    if (!sc) return

    // Live Combined LTP
    const combEl = document.getElementById("scalper-card-combined")
    if (combEl && sc.current_combined_price) {
      combEl.textContent = `₹${sc.current_combined_price.toFixed(2)}`
    }

    // Live Points Gain / Loss & Percentage Return
    const ptsEl = document.getElementById("scalper-card-points")
    if (ptsEl && sc.points_pnl !== undefined) {
      const isPos = sc.points_pnl >= 0
      if (sc.strategy_type === "gamma_70_outlier" && sc.percentage_return !== undefined) {
        ptsEl.innerHTML = `${isPos ? '+' : ''}${sc.percentage_return.toFixed(2)}% <span style="font-size: 11px; font-weight: 400; color: var(--text-muted);">(${isPos ? '+' : ''}${sc.points_pnl.toFixed(2)} pts)</span>`
      } else {
        ptsEl.textContent = `${isPos ? '+' : ''}${sc.points_pnl.toFixed(2)} pts`
      }
      ptsEl.className = `mono ${isPos ? 'bull-text' : 'bear-text'}`
    }

    // Time Stop Countdown for 70% Gamma Outlier
    const timeStopEl = document.getElementById("scalper-time-stop")
    if (timeStopEl && sc.seconds_in_trade !== undefined) {
      const remaining = Math.max(0, 300 - sc.seconds_in_trade)
      timeStopEl.textContent = `⏳ Hold Time: ${sc.seconds_in_trade}s / 300s (Time Stop: ${remaining}s left)`
    }

    // Live Unrealized Scalp P&L
    const pnlEl = document.getElementById("scalper-card-pnl")
    if (pnlEl && sc.pnl_amount !== undefined) {
      const isPos = sc.pnl_amount >= 0
      pnlEl.textContent = `${isPos ? '+' : ''}₹${this.formatNumber(sc.pnl_amount)}`
      pnlEl.className = `mono ${isPos ? 'bull-text' : 'bear-text'}`
    }

    // Visual Gauge Pin Position
    const pinEl = document.getElementById("scalper-gauge-pin")
    if (pinEl && sc.stop_loss_limit && sc.take_profit_target && sc.current_combined_price) {
      const range = Math.max(sc.take_profit_target - sc.stop_loss_limit, 15.0)
      const pct = Math.min(Math.max(((sc.current_combined_price - sc.stop_loss_limit) / range) * 100, 0), 100)
      pinEl.style.left = `${pct}%`
    }

    // CE LTP
    const ceEl = document.getElementById("scalper-card-ce-ltp")
    if (ceEl && sc.ce_ltp) {
      ceEl.textContent = `LTP: ₹${sc.ce_ltp.toFixed(2)}`
    }

    // PE LTP
    const peEl = document.getElementById("scalper-card-pe-ltp")
    if (peEl && sc.pe_ltp) {
      peEl.textContent = `LTP: ₹${sc.pe_ltp.toFixed(2)}`
    }

    // Real-time Event Logs
    const logsBox = document.getElementById("scalper-event-logs")
    if (logsBox && Array.isArray(sc.logs) && sc.logs.length > 0) {
      const html = sc.logs.slice().reverse().map(l => `
        <div class="scalper-log-item">
          <span style="color: #60a5fa;">${l.time}</span>
          <span>${l.message}</span>
        </div>
      `).join("")
      logsBox.innerHTML = html
    }
  }

  updateIndex(name, idx) {
    if (!idx) return
    const ltpEl = document.getElementById(`${name}-ltp`)
    const chgEl = document.getElementById(`${name}-change`)

    if (ltpEl) {
      ltpEl.textContent = idx.price.toFixed(2)
    }

    if (chgEl) {
      const sign = idx.change >= 0 ? "+" : ""
      chgEl.textContent = `${sign}${idx.change.toFixed(2)} (${sign}${idx.change_percent.toFixed(2)}%)`
      chgEl.className = `index-change mono ${idx.change >= 0 ? 'bull-text' : 'bear-text'}`
    }
  }

  updateTradingWindow(tw) {
    if (!tw) return
    const badgeEl = document.getElementById("market-session-badge")
    const dotEl = document.getElementById("market-session-dot")
    const textEl = document.getElementById("market-session-text")
    const feedBadge = document.getElementById("market-feed-badge")
    const feedDot = document.getElementById("market-feed-dot")
    const feedText = document.getElementById("market-feed-text")

    const scalperActive = tw.is_active
    const exchangeOpen = tw.exchange_open !== undefined ? tw.exchange_open : tw.is_active

    if (badgeEl && dotEl && textEl) {
      if (scalperActive) {
        badgeEl.style.borderColor = "#10b981"
        badgeEl.style.background = "rgba(16, 185, 129, 0.12)"
        dotEl.style.background = "#10b981"
        dotEl.style.animation = ""
        dotEl.style.boxShadow = ""
        textEl.style.color = "#34d399"
        textEl.textContent = "INDICES LIVE (9:30 - 3:15 IST)"
      } else {
        badgeEl.style.borderColor = "#ef4444"
        badgeEl.style.background = "rgba(239, 68, 68, 0.12)"
        dotEl.style.background = "#ef4444"
        dotEl.style.animation = "none"
        dotEl.style.boxShadow = "none"
        textEl.style.color = "#f87171"
        textEl.textContent = "MARKET CLOSED (Opens 9:30 AM IST)"
      }
    }

    if (feedBadge && feedDot && feedText) {
      if (exchangeOpen) {
        feedBadge.style.borderColor = "#10b981"
        feedBadge.style.background = "rgba(16, 185, 129, 0.12)"
        feedDot.style.background = "#10b981"
        feedDot.style.animation = ""
        feedDot.style.boxShadow = ""
        feedText.style.color = "#34d399"
        feedText.textContent = "LIVE STREAMING (NSE/BSE)"
      } else {
        feedBadge.style.borderColor = "#64748b"
        feedBadge.style.background = "rgba(100, 116, 139, 0.12)"
        feedDot.style.background = "#64748b"
        feedDot.style.animation = "none"
        feedDot.style.boxShadow = "none"
        feedText.style.color = "#94a3b8"
        feedText.textContent = "PRICES FROZEN AT CLOSE"
      }
    }
  }

  filterWatchlist(event) {
    const query = event.target.value.toLowerCase().trim()
    const rows = document.querySelectorAll("#watchlist-container .watchlist-row")

    rows.forEach(row => {
      const symbol = row.dataset.symbol || ""
      const isVisible = query === "" || symbol.includes(query)
      row.style.display = isVisible ? "flex" : "none"
    })
  }

  flashElement(el, type) {
    const originalBg = el.style.backgroundColor
    el.style.backgroundColor = type === "green" ? "rgba(8, 153, 129, 0.3)" : "rgba(242, 54, 69, 0.3)"
    el.style.transition = "background-color 0.4s ease"
    setTimeout(() => {
      el.style.backgroundColor = originalBg || ""
    }, 400)
  }

  formatNumber(val) {
    return Number(val || 0).toLocaleString("en-IN", {
      minimumFractionDigits: 2,
      maximumFractionDigits: 2
    })
  }
}

