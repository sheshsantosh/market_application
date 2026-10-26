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
    try {
      const csrfToken = document.querySelector('meta[name="csrf-token"]')?.getAttribute("content")
      const layoutEl = document.querySelector(".terminal-layout")
      const sym = layoutEl?.dataset.chartSymbolValue || "NIFTY 50"
      const underlying = sym.includes("SENSEX") ? "SENSEX" : (sym.includes("BANKNIFTY") ? "BANKNIFTY" : "NIFTY 50")

      const response = await fetch("/market/tick", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": csrfToken || ""
        },
        body: JSON.stringify({ underlying: underlying })
      })

      if (!response.ok) return
      const data = await response.json()
      this.updateMarketState(data)

      // Emit tick event so chart controller updates the active candle
      window.dispatchEvent(new CustomEvent("market:tick", { detail: data }))
    } catch (err) {
      // Ignore network errors during navigation
    }
  }

  updateMarketState(data) {
    if (!data) return

    // 1. Update Global Indices Tickers
    if (data.indices) {
      this.updateIndex("nifty", data.indices.nifty)
      this.updateIndex("sensex", data.indices.sensex)
      this.updateIndex("banknifty", data.indices.banknifty)
      this.updateIndex("gold", data.indices.gold)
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
      const targetIdx = activeUnderlying.includes("SENSEX")
        ? data.indices.sensex
        : (activeUnderlying.includes("BANKNIFTY") ? data.indices.banknifty : data.indices.nifty)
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
          ltpEl.textContent = inst.last_price.toFixed(2)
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
        const pnlEl = document.getElementById(`pos-pnl-${pos.id}`)
        const pctEl = document.getElementById(`pos-pct-${pos.id}`)
        const ltpEl = document.getElementById(`pos-ltp-${pos.id}`)
        const valEl = document.getElementById(`pos-val-${pos.id}`)

        if (ltpEl) ltpEl.textContent = `₹${pos.last_price.toFixed(2)}`
        if (valEl) valEl.textContent = `₹${this.formatNumber(pos.current_value)}`

        if (pnlEl) {
          const isPos = pos.unrealized_pnl >= 0
          pnlEl.textContent = `${isPos ? '+' : ''}₹${this.formatNumber(pos.unrealized_pnl)}`
          pnlEl.className = `text-right mono ${isPos ? 'bull-text' : 'bear-text'}`
        }

        if (pctEl) {
          const isPos = pos.pnl_percentage >= 0
          pctEl.textContent = `${isPos ? '+' : ''}${pos.pnl_percentage.toFixed(2)}%`
          pctEl.className = `text-right mono ${isPos ? 'bull-text' : 'bear-text'}`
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

    // Live Points Gain / Loss
    const ptsEl = document.getElementById("scalper-card-points")
    if (ptsEl && sc.points_pnl !== undefined) {
      const isPos = sc.points_pnl >= 0
      ptsEl.textContent = `${isPos ? '+' : ''}${sc.points_pnl.toFixed(2)} pts`
      ptsEl.className = `mono ${isPos ? 'bull-text' : 'bear-text'}`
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

