require 'rails_helper'

RSpec.describe Auth, type: :model do
  describe 'Auth session service' do
    it 'returns a valid hash for the configured email/password pair' do
      expect(Auth.new(Setting.admin_email, 'admin').hashed_id).to be_instance_of(String)
    end

    it 'returns nil for a wrong email' do
      expect(Auth.new('wrong@email', 'admin').hashed_id).to be_nil
    end

    it 'returns nil for a wrong password' do
      expect(Auth.new(Setting.admin_email, 'admin1').hashed_id).to be_nil
    end

    it 'returns nil when the admin account is not configured yet' do
      reset_admin_credentials!

      expect(Auth.configured?).to be(false)
      expect(Auth.new('admin@admin', 'admin').hashed_id).to be_nil
    end
  end

  describe '.setup!' do
    before { reset_admin_credentials! }

    it 'stores the email and a password that authenticates' do
      Auth.setup!(email: 'owner@example.com', password: 'long_enough_password',
                  password_confirmation: 'long_enough_password')

      expect(Setting.admin_email).to eq('owner@example.com')
      expect(Auth.configured?).to be(true)
      expect(Auth.new('owner@example.com', 'long_enough_password').hashed_id).to be_present
    end

    it 'rejects a short password' do
      expect do
        Auth.setup!(email: 'owner@example.com', password: 'short', password_confirmation: 'short')
      end.to raise_error(Auth::PasswordTooShort)
    end

    it 'rejects mismatched passwords' do
      expect do
        Auth.setup!(email: 'owner@example.com', password: 'long_enough_password',
                    password_confirmation: 'different_password')
      end.to raise_error(Auth::PasswordMismatch)
    end

    it 'rejects a blank email' do
      expect do
        Auth.setup!(email: ' ', password: 'long_enough_password',
                    password_confirmation: 'long_enough_password')
      end.to raise_error(Auth::EmailRequired)
    end
  end

  describe '.change_password!' do
    it 'sets a new password that authenticates' do
      Auth.change_password!('new_secret')

      expect(Auth.new(Setting.admin_email, 'new_secret').hashed_id).to be_instance_of(String)
    end

    it 'rejects blank and short passwords' do
      expect { Auth.change_password!('') }.to raise_error(Auth::PasswordTooShort)
      expect { Auth.change_password!('short') }.to raise_error(Auth::PasswordTooShort)
    end
  end
end
