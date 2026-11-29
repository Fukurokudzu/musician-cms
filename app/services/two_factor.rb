require 'rotp'
require 'rqrcode'
require 'base64'

# Optional TOTP second factor for the single admin account.
#
# The TOTP secret and the bcrypt hashes of the recovery codes are encrypted
# with a key derived from secret_key_base before they are stored in Setting.
# A database dump alone therefore does not let an attacker generate codes;
# they would also need the credentials volume (secret_key_base).
class TwoFactor
  ISSUER = 'Musician CMS'.freeze
  RECOVERY_CODE_COUNT = 8
  RECOVERY_CODE_HEX_BYTES = 5 # 10 hex chars, displayed as xxxxx-xxxxx
  DRIFT_SECONDS = 30

  class << self
    def enabled?
      Setting.totp_enabled? && secret.present?
    end

    def secret
      decrypt(Setting.totp_secret)
    end

    def provisioning_uri(secret, email: Setting.admin_email)
      ROTP::TOTP.new(secret, issuer: Setting.page_title.presence || ISSUER).provisioning_uri(email)
    end

    # SVG QR code as a data URI, so the view can use a plain image_tag and
    # never needs to mark generated markup as html_safe.
    def qr_data_uri(secret, email: Setting.admin_email)
      svg = RQRCode::QRCode.new(provisioning_uri(secret, email:)).as_svg(
        module_size: 4, standalone: true, viewbox: true, use_path: true
      )
      "data:image/svg+xml;base64,#{Base64.strict_encode64(svg)}"
    end

    def verify(secret, code)
      return false if secret.blank? || code.blank?

      ROTP::TOTP.new(secret).verify(code.to_s.strip, drift_behind: DRIFT_SECONDS,
                                                     drift_ahead: DRIFT_SECONDS).present?
    end

    def verify_current(code)
      verify(secret, code)
    end

    def generate_secret
      ROTP::Base32.random
    end

    # Confirms the pending secret with a code from the authenticator, then
    # persists it and returns the one-time recovery codes. Returns nil when the
    # code does not match (nothing is written in that case).
    def enable!(pending_secret, code)
      return nil unless verify(pending_secret, code)

      codes = generate_recovery_codes
      hashes = codes.map { |recovery_code| BCrypt::Password.create(normalize_recovery_code(recovery_code)).to_s }

      ActiveRecord::Base.transaction do
        Setting.totp_secret = encrypt(pending_secret)
        Setting.totp_recovery_codes = encrypt(JSON.generate(hashes))
        Setting.totp_enabled = true
      end

      codes
    end

    def disable!
      ActiveRecord::Base.transaction do
        Setting.totp_enabled = false
        Setting.totp_secret = ''
        Setting.totp_recovery_codes = ''
      end
      Setting.clear_cache
    end

    # Consumes a recovery code if it matches; each code works exactly once.
    def consume_recovery_code(code)
      normalized = normalize_recovery_code(code)
      return false if normalized.blank?

      hashes = recovery_code_hashes
      index = hashes.index { |hash| BCrypt::Password.new(hash) == normalized }
      return false unless index

      hashes.delete_at(index)
      Setting.totp_recovery_codes = encrypt(JSON.generate(hashes))
      true
    rescue BCrypt::Errors::InvalidHash
      false
    end

    def recovery_codes_remaining
      recovery_code_hashes.size
    end

    private

    def generate_recovery_codes
      Array.new(RECOVERY_CODE_COUNT) do
        SecureRandom.hex(RECOVERY_CODE_HEX_BYTES).scan(/.{5}/).join('-')
      end
    end

    def normalize_recovery_code(code)
      code.to_s.downcase.gsub(/[\s-]/, '')
    end

    def recovery_code_hashes
      raw = decrypt(Setting.totp_recovery_codes)
      return [] if raw.blank?

      JSON.parse(raw)
    rescue JSON::ParserError
      []
    end

    def encrypt(value)
      return '' if value.blank?

      encryptor.encrypt_and_sign(value)
    end

    def decrypt(value)
      return nil if value.blank?

      encryptor.decrypt_and_verify(value)
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      nil
    end

    def encryptor
      @encryptor ||= ActiveSupport::MessageEncryptor.new(
        Rails.application.key_generator.generate_key('musician-cms/two-factor', 32)
      )
    end
  end
end
