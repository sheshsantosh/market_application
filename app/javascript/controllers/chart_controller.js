import { Controller } from "@hotwired/stimulus"
import { createChart } from "lightweight-charts"

export default class extends Controller {
  static targets = ["container"]
  static values = {
    instrumentId: Number,
    symbol: String,
    timeframe: { type: String, default: "5m" }
  }

  connect() {
    this.chart = null
    this.candlestickSeries = null
    this.volumeSeries = null
    this.lastCandle = null

    // Give layout a frame to size container
    requestAnimationFrame(() => {
      this.initChart()
      this.loadCandles()
    })

    this.onTickHandler = this.handleLiveTick.bind(this)
    window.addEventListener("market:tick", this.onTickHandler)
    this.onResizeHandler = this.handleResize.bind(this)
    window.addEventListener("resize", this.onResizeHandler)
  }

  disconnect() {
    window.removeEventListener("market:tick", this.onTickHandler)
    window.removeEventListener("resize", this.onResizeHandler)
    if (this.chart) {
      this.chart.remove()
      this.chart = null
    }
  }

  initChart() {
    const container = this.containerTarget
    if (!container) return

    const width = container.clientWidth || 800
    const height = container.clientHeight || 500

    try {
      this.chart = createChart(container, {
        width: width,
        height: height,
        layout: {
          background: { color: "#0b0e14" },
          textColor: "#9598a1",
          fontSize: 12,
          fontFamily: "-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif"
        },
        grid: {
          vertLines: { color: "#171b26" },
          horzLines: { color: "#171b26" }
        },
        crosshair: {
          mode: 1
        },
        rightPriceScale: {
          borderColor: "#262b38",
          autoScale: true,
          scaleMargins: {
            top: 0.1,
            bottom: 0.2
          }
        },
        timeScale: {
          borderColor: "#262b38",
          timeVisible: true,
          secondsVisible: false
        }
      })

      // Add Candlestick Series (TradingView colors)
      this.candlestickSeries = this.chart.addCandlestickSeries({
        upColor: "#089981",
        downColor: "#f23645",
        borderVisible: false,
        wickUpColor: "#089981",
        wickDownColor: "#f23645"
      })

      // Add Volume Series at bottom
      this.volumeSeries = this.chart.addHistogramSeries({
        color: "#26a69a",
        priceFormat: {
          type: "volume"
        },
        priceScaleId: "",
        scaleMargins: {
          top: 0.8,
          bottom: 0
        }
      })
    } catch (e) {
      console.warn("Lightweight-charts init fallback:", e)
      this.renderCanvasFallback(container)
    }
  }

  async loadCandles() {
    if (!this.instrumentIdValue) return

    try {
      const url = `/instruments/${this.instrumentIdValue}/candles?timeframe=${this.timeframeValue}`
      const res = await fetch(url)
      const data = await res.json()

      if (!Array.isArray(data) || data.length === 0) return

      if (this.candlestickSeries && this.chart) {
        const candleData = data.map(d => ({
          time: d.time,
          open: d.open,
          high: d.high,
          low: d.low,
          close: d.close
        }))

        const volumeData = data.map(d => ({
          time: d.time,
          value: d.volume,
          color: d.close >= d.open ? "rgba(8, 153, 129, 0.4)" : "rgba(242, 54, 69, 0.4)"
        }))

        this.candlestickSeries.setData(candleData)
        if (this.volumeSeries) {
          this.volumeSeries.setData(volumeData)
        }

        this.lastCandle = { ...data[data.length - 1] }
        this.chart.timeScale().fitContent()
      } else {
        this.renderCanvasData(data)
      }
    } catch (err) {
      console.error("Failed to load candlestick data:", err)
    }
  }

  changeTimeframe(event) {
    const btn = event.currentTarget
    const tf = btn.dataset.tf
    if (!tf) return

    // Update active button state
    btn.parentElement.querySelectorAll(".tf-btn").forEach(b => b.classList.remove("active"))
    btn.classList.add("active")

    this.timeframeValue = tf
    this.loadCandles()
  }

  handleLiveTick(event) {
    const { instruments } = event.detail
    if (!instruments || !this.lastCandle) return

    const currentInst = instruments.find(i => i.id === this.instrumentIdValue)
    if (!currentInst) return

    const newPrice = currentInst.last_price
    this.lastCandle.close = newPrice
    this.lastCandle.high = Math.max(this.lastCandle.high, newPrice)
    this.lastCandle.low = Math.min(this.lastCandle.low, newPrice)

    if (this.candlestickSeries) {
      this.candlestickSeries.update({
        time: this.lastCandle.time,
        open: this.lastCandle.open,
        high: this.lastCandle.high,
        low: this.lastCandle.low,
        close: this.lastCandle.close
      })
    }
  }

  handleResize() {
    if (this.chart && this.containerTarget) {
      this.chart.applyOptions({
        width: this.containerTarget.clientWidth,
        height: this.containerTarget.clientHeight
      })
    }
  }

  renderCanvasFallback(container) {
    container.innerHTML = '<canvas id="fallback-chart-canvas" style="width: 100%; height: 100%; display: block;"></canvas>'
  }

  renderCanvasData(data) {
    const canvas = document.getElementById("fallback-chart-canvas")
    if (!canvas) return
    const ctx = canvas.getContext("2d")
    const dpr = window.devicePixelRatio || 1
    canvas.width = canvas.clientWidth * dpr
    canvas.height = canvas.clientHeight * dpr
    ctx.scale(dpr, dpr)

    const w = canvas.clientWidth
    const h = canvas.clientHeight
    ctx.fillStyle = "#0b0e14"
    ctx.fillRect(0, 0, w, h)

    if (data.length === 0) return

    const minPrice = Math.min(...data.map(d => d.low))
    const maxPrice = Math.max(...data.map(d => d.high))
    const priceRange = Math.max(maxPrice - minPrice, 1)

    const candleWidth = Math.max((w / data.length) * 0.7, 3)
    const step = w / data.length

    data.forEach((d, i) => {
      const x = (i * step) + (step / 2)
      const openY = h - ((d.open - minPrice) / priceRange * (h - 60) + 30)
      const closeY = h - ((d.close - minPrice) / priceRange * (h - 60) + 30)
      const highY = h - ((d.high - minPrice) / priceRange * (h - 60) + 30)
      const lowY = h - ((d.low - minPrice) / priceRange * (h - 60) + 30)

      const isBull = d.close >= d.open
      ctx.strokeStyle = isBull ? "#089981" : "#f23645"
      ctx.fillStyle = isBull ? "#089981" : "#f23645"

      // Wick
      ctx.beginPath()
      ctx.moveTo(x, highY)
      ctx.lineTo(x, lowY)
      ctx.stroke()

      // Body
      const topY = Math.min(openY, closeY)
      const bodyH = Math.max(Math.abs(closeY - openY), 2)
      ctx.fillRect(x - (candleWidth / 2), topY, candleWidth, bodyH)
    })
  }
}

