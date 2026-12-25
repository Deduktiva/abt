require "rqrcode_core"

# EPC QR code ("GiroCode") per EPC069-12 v3.0: a SEPA credit transfer that a
# banking app pre-fills from a scan. Only offered to customers whose country
# is listed in Settings.epc_qr.countries, because outside those countries few
# banking apps can read it and the code would just be noise on the PDF.
class EpcQrCode
  QUIET_ZONE = 4
  MAX_AMOUNT = BigDecimal("999999999.99")
  IBAN_FORMAT = /\A[A-Z]{2}\d{2}[A-Z0-9]{11,30}\z/
  BIC_FORMAT = /\A[A-Z0-9]{8}([A-Z0-9]{3})?\z/

  def self.countries
    Array(Settings.epc_qr&.countries).map { |c| c.to_s.upcase }
  end

  def self.for_invoice(invoice, issuer, reference:)
    return nil unless countries.include?(invoice.customer_country_iso2.to_s.upcase)
    return nil unless (issuer.currency.presence || "EUR") == "EUR"

    code = new(
      name: issuer.legal_name,
      iban: issuer.bankaccount_number,
      bic: issuer.bankaccount_bic,
      amount: invoice.sum_total,
      reference: reference
    )
    code.valid? ? code : nil
  end

  def initialize(name:, iban:, bic:, amount:, reference:)
    @name = name.to_s.strip
    @iban = iban.to_s.gsub(/\s/, "").upcase
    @bic = bic.to_s.gsub(/\s/, "").upcase
    @amount = amount.to_d.round(2)
    @reference = reference.to_s.strip
  end

  def valid?
    @name.present? && valid_iban? && @amount.positive? && @amount <= MAX_AMOUNT
  end

  def payload
    [
      "BCD",
      "002",
      "1",
      "SCT",
      BIC_FORMAT.match?(@bic) ? @bic : "",
      @name[0, 70],
      @iban,
      format("EUR%.2f", @amount),
      "",
      "",
      @reference[0, 140]
    ].join("\n")
  end

  # Side length in modules, quiet zone included.
  def size
    qr.module_count + 2 * QUIET_ZONE
  end

  # SVG path data drawing every dark module, one rectangle per horizontal run.
  def svg_path
    qr.modules.each_with_index.flat_map do |row, y|
      runs(row).map { |x, len| "M#{x + QUIET_ZONE} #{y + QUIET_ZONE}h#{len}v1h-#{len}z" }
    end.join
  end

  private

  # EPC069-12 mandates error correction level M.
  def qr
    @qr ||= RQRCodeCore::QRCode.new(payload, level: :m, mode: :byte_8bit)
  end

  def runs(row)
    row.each_with_index.chunk_while { |(a, _), (b, _)| a == b }
       .select { |chunk| chunk.first.first }
       .map { |chunk| [ chunk.first.last, chunk.size ] }
  end

  def valid_iban?
    return false unless IBAN_FORMAT.match?(@iban)
    rearranged = (@iban[4..] + @iban[0, 4]).gsub(/[A-Z]/) { |c| (c.ord - 55).to_s }
    rearranged.to_i % 97 == 1
  end
end
