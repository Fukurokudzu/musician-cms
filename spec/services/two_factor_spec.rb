require 'rails_helper'

RSpec.describe TwoFactor, type: :model do
  let(:secret) { ROTP::Base32.random }

  def valid_code
    ROTP::TOTP.new(secret).now
  end

  describe '.enabled?' do
    it 'is false by default' do
      expect(described_class.enabled?).to be(false)
    end

    it 'is true after enrollment' do
      described_class.enable!(secret, valid_code)
      expect(described_class.enabled?).to be(true)
      expect(described_class.secret).to eq(secret)
    end
  end

  describe '.enable!' do
    it 'returns nil and stores nothing when the code is wrong' do
      expect(described_class.enable!(secret, '000000')).to be_nil
      expect(described_class.enabled?).to be(false)
      expect(Setting.totp_enabled?).to be(false)
    end

    it 'encrypts the secret at rest' do
      described_class.enable!(secret, valid_code)
      expect(Setting.totp_secret).not_to include(secret)
    end

    it 'returns one-time recovery codes and stores only hashes' do
      codes = described_class.enable!(secret, valid_code)

      expect(codes.size).to eq(described_class::RECOVERY_CODE_COUNT)
      expect(codes.uniq.size).to eq(codes.size)
      codes.each { |code| expect(code).to match(/\A[0-9a-f]{5}-[0-9a-f]{5}\z/) }

      stored = Setting.totp_recovery_codes
      codes.each { |code| expect(stored).not_to include(code.delete('-')) }
      expect(described_class.recovery_codes_remaining).to eq(codes.size)
    end
  end

  describe '.verify' do
    it 'accepts a current code and rejects a wrong one' do
      expect(described_class.verify(secret, valid_code)).to be(true)
      expect(described_class.verify(secret, '000000')).to be(false)
      expect(described_class.verify(secret, '')).to be(false)
      expect(described_class.verify(nil, valid_code)).to be(false)
    end
  end

  describe '.consume_recovery_code' do
    it 'consumes each code exactly once' do
      codes = described_class.enable!(secret, valid_code)

      expect(described_class.consume_recovery_code(codes.first)).to be(true)
      expect(described_class.consume_recovery_code(codes.first)).to be(false)
      expect(described_class.recovery_codes_remaining).to eq(codes.size - 1)
    end

    it 'accepts the code without the dash' do
      codes = described_class.enable!(secret, valid_code)

      expect(described_class.consume_recovery_code(codes.first.delete('-'))).to be(true)
    end
  end

  describe '.disable!' do
    it 'clears the flag, secret and recovery codes' do
      described_class.enable!(secret, valid_code)
      described_class.disable!

      expect(described_class.enabled?).to be(false)
      expect(Setting.totp_secret).to eq('')
      expect(Setting.totp_recovery_codes).to eq('')
      expect(described_class.recovery_codes_remaining).to eq(0)
    end
  end
end
