require "test_helper"

class EpcQrCodeTest < ActiveSupport::TestCase
  setup do
    @invoice = invoices(:draft_invoice)
    @invoice.update_columns(customer_country_iso2: "AT", sum_total: 1234.5)
    @issuer = businesses(:one)
    @issuer.update_columns(bankaccount_number: "AT61 1904 3002 3457 3201", bankaccount_bic: "GIBAATWWXXX")
  end

  def code
    EpcQrCode.for_invoice(@invoice, @issuer, reference: "R2026-0042")
  end

  test "payload follows EPC069-12 version 002 line layout" do
    expected = [
      "BCD", "002", "1", "SCT", "GIBAATWWXXX", @issuer.legal_name,
      "AT611904300234573201", "EUR1234.50", "", "", "R2026-0042"
    ].join("\n")
    assert_equal expected, code.payload
  end

  test "leaves the optional BIC line empty when the stored BIC is malformed" do
    @issuer.update_columns(bankaccount_bic: "BICBICBICBIC")
    assert_equal "", code.payload.lines[4].chomp
  end

  test "truncates the beneficiary name to 70 characters" do
    @issuer.update_columns(legal_name: "X" * 80)
    assert_equal "X" * 70, code.payload.lines[5].chomp
  end

  test "is nil for a customer country outside the configured list" do
    @invoice.update_columns(customer_country_iso2: "NL")
    assert_nil code
  end

  test "is nil when the issuer IBAN fails its checksum" do
    @issuer.update_columns(bankaccount_number: "AT62 1904 3002 3457 3201")
    assert_nil code
  end

  test "is nil when the invoice total is not positive" do
    @invoice.update_columns(sum_total: 0)
    assert_nil code
  end

  test "is nil when the issuer does not bill in EUR" do
    @issuer.update_columns(currency: "CHF")
    assert_nil code
  end

  test "svg path stays inside the quiet zone" do
    coords = code.svg_path.scan(/M(\d+) (\d+)/).flatten.map(&:to_i)
    assert_equal EpcQrCode::QUIET_ZONE, coords.min
    assert_operator coords.max, :<, code.size - EpcQrCode::QUIET_ZONE
  end
end
