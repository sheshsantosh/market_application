import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "form", "instrumentId", "sideInput", "productInput", "typeInput",
    "buyBtn", "sellBtn", "misBtn", "cncBtn", "mktBtn", "limitBtn", "slBtn",
    "quantityInput", "priceInput", "triggerInput", "priceGroup", "triggerGroup",
    "requiredMargin", "submitBtn",
    "modal", "modalInstId", "modalSide", "modalSymbol", "modalPrice",
    "modalQty", "modalBuyBtn", "modalSellBtn", "modalSubmitBtn"
  ]

  static values = {
    lotSize: { type: Number, default: 1 },
    ltp: { type: Number, default: 0.0 }
  }

  connect() {
    this.calculateMargin()
  }

  setSide(event) {
    const side = event.currentTarget.dataset.side
    if (!side) return

    this.sideInputValue = side
    this.sideInputTarget.value = side

    const isBuy = side === "BUY"
    this.buyBtnTarget.classList.toggle("active", isBuy)
    this.sellBtnTarget.classList.toggle("active", !isBuy)

    this.submitBtnTarget.className = `btn-submit-order ${isBuy ? 'buy' : 'sell'}`
    const symbol = this.element.dataset.chartSymbolValue || "INSTRUMENT"
    this.submitBtnTarget.textContent = `${side} ${symbol}`
  }

  setProduct(event) {
    const prod = event.currentTarget.dataset.product
    if (!prod) return

    this.productInputTarget.value = prod
    this.misBtnTarget.classList.toggle("active", prod === "MIS")
    this.cncBtnTarget.classList.toggle("active", prod === "CNC")

    this.calculateMargin()
  }

  setType(event) {
    const type = event.currentTarget.dataset.type
    if (!type) return

    this.typeInputTarget.value = type
    this.mktBtnTarget.classList.toggle("active", type === "MARKET")
    this.limitBtnTarget.classList.toggle("active", type === "LIMIT")
    this.slBtnTarget.classList.toggle("active", type === "SL")

    // Show/hide price and trigger inputs
    if (this.hasPriceGroupTarget) {
      this.priceGroupTarget.style.display = type === "MARKET" ? "none" : "flex"
    }
    if (this.hasTriggerGroupTarget) {
      this.triggerGroupTarget.style.display = type === "SL" ? "flex" : "none"
    }

    this.calculateMargin()
  }

  addLots(event) {
    const lots = parseInt(event.currentTarget.dataset.lots || "1", 10)
    const lotSize = this.lotSizeValue || 1
    const currentQty = parseInt(this.quantityInputTarget.value || "0", 10)
    const newQty = currentQty + (lots * lotSize)

    this.quantityInputTarget.value = newQty
    this.calculateMargin()
  }

  calculateMargin() {
    if (!this.hasQuantityInputTarget || !this.hasRequiredMarginTarget) return

    const qty = parseInt(this.quantityInputTarget.value || "0", 10)
    const orderType = this.typeInputTarget?.value || "MARKET"
    const productType = this.productInputTarget?.value || "MIS"

    let price = this.ltpValue || 0.0
    if (orderType === "LIMIT" && this.hasPriceInputTarget) {
      const p = parseFloat(this.priceInputTarget.value)
      if (p > 0) price = p
    }

    const orderValue = qty * price
    const margin = productType === "MIS" ? orderValue * 0.20 : orderValue

    this.requiredMarginTarget.textContent = `₹${margin.toLocaleString('en-IN', {
      minimumFractionDigits: 2,
      maximumFractionDigits: 2
    })}`
  }

  quickSelect(event) {
    event.preventDefault()
    event.stopPropagation()
    const btn = event.currentTarget
    const instId = btn.dataset.instId
    const symbol = btn.dataset.symbol
    const side = btn.dataset.side
    const lot = parseInt(btn.dataset.lot || "1", 10)
    const price = parseFloat(btn.dataset.price || "0.0")

    if (this.hasInstrumentIdTarget) {
      this.instrumentIdTarget.value = instId
      this.lotSizeValue = lot
      this.ltpValue = price
      this.quantityInputTarget.value = lot
      this.quantityInputTarget.step = lot
      this.quantityInputTarget.min = lot
      this.setSide({ currentTarget: { dataset: { side: side } } })
      this.calculateMargin()

      // Redirect or highlight
      const url = new URL(window.location.href)
      url.searchParams.set("instrument_id", instId)
      window.location.href = url.toString()
    }
  }

  // Option Chain Fast Order Modal Handlers
  openModal(event) {
    event.preventDefault()
    const btn = event.currentTarget
    const instId = btn.dataset.instId
    const symbol = btn.dataset.symbol
    const side = btn.dataset.side || "BUY"
    const lot = parseInt(btn.dataset.lot || "1", 10)
    const price = parseFloat(btn.dataset.price || "0.0")

    if (this.hasModalTarget) {
      this.modalInstIdTarget.value = instId
      this.modalSymbolTarget.textContent = symbol
      this.modalPriceTarget.textContent = `₹${price.toFixed(2)}`
      this.modalQtyTarget.value = lot
      this.modalQtyTarget.step = lot
      this.modalQtyTarget.min = lot

      this.setModalSide({ currentTarget: { dataset: { side: side } } })
      this.modalTarget.classList.add("open")
    }
  }

  closeModal() {
    if (this.hasModalTarget) {
      this.modalTarget.classList.remove("open")
    }
  }

  setModalSide(event) {
    const side = event.currentTarget.dataset.side || "BUY"
    if (!this.hasModalSideTarget) return

    this.modalSideTarget.value = side
    const isBuy = side === "BUY"
    this.modalBuyBtnTarget.classList.toggle("active", isBuy)
    this.modalSellBtnTarget.classList.toggle("active", !isBuy)

    this.modalSubmitBtnTarget.className = `btn-submit-order ${isBuy ? 'buy' : 'sell'}`
    this.modalSubmitBtnTarget.textContent = `${side} OPTION`
  }
}

