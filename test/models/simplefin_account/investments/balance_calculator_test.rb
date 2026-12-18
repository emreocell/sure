require "test_helper"

class SimplefinAccount::Investments::BalanceCalculatorTest < ActiveSupport::TestCase
  [ nil, [] ].each do |holdings|
    test "cash respects #{holdings.inspect} saved holdings alongside a legacy raw snapshot" do
      source = SimplefinAccount.new(current_balance: 200, raw_holdings_payload: holdings,
        raw_payload: { holdings: [ { symbol: "AAPL", market_value: "100" } ] })

      cash = SimplefinAccount::Investments::BalanceCalculator.new(source).cash_balance

      assert_equal holdings.nil? ? 100 : 200, cash
    end
  end

  test "a negative market_value is valued at the holding's latest stored price, not counted as cash" do
    # AAPL's latest fixture price is 215 USD today.
    source = SimplefinAccount.new(current_balance: 2200, currency: "USD", raw_holdings_payload: [
      { "symbol" => "AAPL", "shares" => "10", "market_value" => "-50.00", "purchase_price" => "0.00", "cost_basis" => "0.00" }
    ])

    assert_equal 2200 - 2150, calculator(source).cash_balance
  end

  test "a negative market_value falls back to a reported price before the stored one" do
    source = SimplefinAccount.new(current_balance: 1000, currency: "USD", raw_holdings_payload: [
      { "symbol" => "AAPL", "shares" => "4", "market_value" => "-12", "price" => "200" }
    ])

    assert_equal 200, calculator(source).cash_balance
  end

  test "a missing market_value with no price at all still counts as zero" do
    source = SimplefinAccount.new(current_balance: 500, currency: "USD", raw_holdings_payload: [
      { "symbol" => "UNKNOWNTICKER", "shares" => "3" }
    ])

    assert_equal 500, calculator(source).cash_balance
  end

  test "an explicit zero market_value stays zero" do
    source = SimplefinAccount.new(current_balance: 300, currency: "USD", raw_holdings_payload: [
      { "symbol" => "AAPL", "shares" => "10", "market_value" => "0" }
    ])

    assert_equal 300, calculator(source).cash_balance
  end

  test "a stored price in another currency is not used" do
    source = SimplefinAccount.new(current_balance: 2200, currency: "EUR", raw_holdings_payload: [
      { "symbol" => "AAPL", "shares" => "10", "market_value" => "-50.00" }
    ])

    assert_equal 2200, calculator(source).cash_balance
  end

  private
    def calculator(source)
      SimplefinAccount::Investments::BalanceCalculator.new(source)
    end
end
