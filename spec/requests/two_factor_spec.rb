require 'rails_helper'

RSpec.describe 'Two-factor login challenge', type: :request do
  let(:secret) { ROTP::Base32.random }
  let(:recovery_codes) { TwoFactor.enable!(secret, ROTP::TOTP.new(secret).now) }

  before { recovery_codes }

  def sign_in_with_password!
    post sessions_path, params: { admin_email: Setting.admin_email, admin_password: 'admin' }
  end

  it 'asks for a code after a correct password instead of signing in' do
    sign_in_with_password!

    expect(response).to redirect_to(two_factor_path)
    expect(session[:hashed_id]).to be_nil
    expect(session[:pending_2fa]).to be_present
    expect(session[:pending_2fa]['hashed_id']).to eq(Setting.admin_hashed_password)
  end

  it 'signs in with a valid code' do
    sign_in_with_password!
    post two_factor_path, params: { code: ROTP::TOTP.new(secret).now }

    expect(response).to redirect_to(admin_path)
    expect(session[:hashed_id]).to eq(Setting.admin_hashed_password)
    expect(session[:pending_2fa]).to be_nil
    sign_in_event = AuditEvent.find_by(action: 'auth.sign_in')
    expect(sign_in_event.metadata['two_factor']).to be(true)
    expect(AuditEvent.where(action: 'auth.sign_in').count).to eq(1)
  end

  it 'rejects an invalid code and does not sign in' do
    sign_in_with_password!
    post two_factor_path, params: { code: '000000' }

    expect(response).to have_http_status(:unprocessable_entity)
    expect(session[:hashed_id]).to be_nil
    expect(session[:pending_2fa]).to be_present
    expect(AuditEvent.where(action: 'auth.two_factor_failed').count).to eq(1)
  end

  it 'accepts a recovery code once' do
    code = recovery_codes.first

    sign_in_with_password!
    post two_factor_path, params: { code: code }

    expect(response).to redirect_to(admin_path)
    expect(AuditEvent.where(action: 'auth.recovery_code_used').count).to eq(1)
    expect(TwoFactor.recovery_codes_remaining).to eq(TwoFactor::RECOVERY_CODE_COUNT - 1)

    delete sign_out_path
    sign_in_with_password!
    post two_factor_path, params: { code: code }

    expect(response).to have_http_status(:unprocessable_entity)
    expect(session[:hashed_id]).to be_nil
  end

  it 'locks the challenge after too many attempts' do
    sign_in_with_password!
    5.times { post two_factor_path, params: { code: '000000' } }

    expect(response).to redirect_to(sign_in_path)
    expect(session[:pending_2fa]).to be_nil
    expect(session[:hashed_id]).to be_nil
  end

  it 'does not show the challenge without a pending password step' do
    get two_factor_path

    expect(response).to redirect_to(sign_in_path)
  end

  it 'cancelling the challenge returns to the sign-in page' do
    sign_in_with_password!
    delete two_factor_path

    expect(response).to redirect_to(sign_in_path)
    expect(session[:pending_2fa]).to be_nil
    expect(session[:hashed_id]).to be_nil
  end
end
