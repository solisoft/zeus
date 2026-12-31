class MarketController < Controller
  def health
    render_json({"value": 1})
  end

  def total
    prices = req["json"]["prices"]
    render_json({"value": Zeus.load("market").total(prices)})
  end

  def risk
    prices = req["json"]["prices"]
    render_json({"value": Zeus.load("market").risk(prices)})
  end
end
