# SimpleFin Investment balance calculator
# SimpleFin provides clear balance and holdings data, so calculations are simpler than Plaid
class SimplefinAccount::Investments::BalanceCalculator
  # How old a stored security price may be to value a holding whose
  # market_value is missing or negative.
  PRICE_MAX_AGE = 10.days

  def initialize(simplefin_account)
    @simplefin_account = simplefin_account
  end

  def balance
    # SimpleFin provides direct balance data
    simplefin_account.current_balance || BigDecimal("0")
  end

  def cash_balance
    # Calculate cash balance as total balance minus non-cash holdings value
    # Money market funds are treated as cash equivalents (settlement funds)
    total_balance = balance
    non_cash_value = non_cash_holdings_value

    cash = total_balance - non_cash_value

    # Allow negative cash to represent margin debt (matching Plaid's approach)
    # Log a warning for debugging, but don't clamp to zero
    if cash.negative?
      Rails.logger.info("SimpleFin: negative cash_balance (#{cash}) for account #{simplefin_account.account_id || simplefin_account.id} - may indicate margin usage or stale data")
    end

    cash
  end

  private
    attr_reader :simplefin_account

    def holdings_data
      @holdings_data ||= simplefin_account.raw_holdings_payload ||
                         simplefin_account.raw_payload&.dig("holdings") ||
                         []
    end

    def non_cash_holdings_value
      return BigDecimal("0") unless holdings_data.present?

      holdings_data.sum do |holding|
        # Skip money market funds - they're cash equivalents
        next BigDecimal("0") if cash_equivalent?(holding)

        holding_value(holding)
      end
    end

    # The holding's market_value, as HoldingsProcessor reads it: an explicit 0
    # is a real value, while a missing, unparseable or negative one is not.
    # Some institutions send the day's gain or loss as a negative market_value;
    # subtracting it would count the whole position as cash. Such a holding is
    # valued at its shares times a reported price, or else times the latest
    # stored price of its security.
    def holding_value(holding)
      market_value = parse_market_value(holding["market_value"]) if holding["market_value"].present?
      return market_value if market_value && !market_value.negative?

      shares = parse_market_value(first_present(holding, %w[shares quantity qty units]))
      return BigDecimal("0") unless shares.positive?

      price = parse_market_value(first_present(holding, %w[purchase_price price unit_price average_cost avg_cost]))
      price = latest_security_price(holding["symbol"]) unless price.positive?
      price ? shares * price : BigDecimal("0")
    end

    def first_present(holding, keys)
      keys.map { |key| holding[key] }.find(&:present?)
    end

    def latest_security_price(symbol)
      ticker = symbol.to_s.upcase.strip
      return if ticker.blank?

      prices = Security::Price.joins(:security)
        .where(securities: { ticker: ticker })
        .where(date: (Date.current - PRICE_MAX_AGE)..Date.current)
      prices = prices.where(currency: simplefin_account.currency) if simplefin_account.currency.present?
      prices.order(date: :desc).pick(:price)
    end

    def cash_equivalent?(holding)
      symbol = holding["symbol"].to_s.upcase.strip
      description = holding["description"].to_s

      # Check known money market tickers (configured in config/initializers/simplefin.rb)
      return true if money_market_tickers.include?(symbol)

      # Check description patterns
      money_market_patterns.any? { |pattern| description.match?(pattern) }
    end

    def money_market_tickers
      Rails.configuration.x.simplefin.money_market_tickers || []
    end

    def money_market_patterns
      Rails.configuration.x.simplefin.money_market_patterns || []
    end

    def parse_market_value(market_value)
      case market_value
      when String
        BigDecimal(market_value)
      when Numeric
        BigDecimal(market_value.to_s)
      else
        BigDecimal("0")
      end
    rescue ArgumentError => e
      Rails.logger.warn "SimpleFin holdings market_value parse error for account #{simplefin_account.account_id || simplefin_account.id}: #{e.message} (value: #{market_value.inspect})"
      BigDecimal("0")
    end
end
