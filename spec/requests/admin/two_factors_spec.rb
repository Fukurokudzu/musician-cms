require 'rails_helper'

RSpec.describe 'Admin two-factor enrollment', type: :request do
  before { sign_in_admin! }

  def enable_two_factor!
    get new_admin_two_factor_path
    secret = session[:pending_totp_secret]
    post admin_two_factor_path, params: { code: ROTP::TOTP.new(secret).now }
    [secret, response.body.scan(%r{<code>([0-9a-f]{5}-[0-9a-f]{5})</code>}).flatten]
  end

  it 'shows the enrollment page with a pending secret' do
    get new_admin_two_factor_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Enable two-factor authentication')
    expect(response.body).to include('data:image/svg+xml;base64,')
    expect(session[:pending_totp_secret]).to be_present
  end

  it 'enables 2FA, persists the encrypted secret and shows recovery codes once' do
    secret, codes = enable_two_factor!

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Recovery codes')
    expect(codes.size).to eq(TwoFactor::RECOVERY_CODE_COUNT)
    expect(TwoFactor.enabled?).to be(true)
    expect(TwoFactor.secret).to eq(secret)
    expect(Setting.totp_secret).not_to include(secret)
    expect(TwoFactor.recovery_codes_remaining).to eq(TwoFactor::RECOVERY_CODE_COUNT)
    expect(AuditEvent.where(action: 'auth.two_factor_enabled').count).to eq(1)
  end

  it 'rejects an invalid code and stays disabled' do
    get new_admin_two_factor_path
    post admin_two_factor_path, params: { code: '000000' }

    expect(response).to have_http_status(:unprocessable_entity)
    expect(TwoFactor.enabled?).to be(false)
    expect(Setting.totp_enabled?).to be(false)
  end

  it 'disables 2FA with the password and a valid code' do
    secret, = enable_two_factor!

    delete admin_two_factor_path, params: { password: 'admin', code: ROTP::TOTP.new(secret).now }

    expect(response).to redirect_to(admin_path)
    expect(TwoFactor.enabled?).to be(false)
    expect(Setting.totp_secret).to eq('')
    expect(AuditEvent.where(action: 'auth.two_factor_disabled').count).to eq(1)
  end

  it 'does not disable 2FA with a wrong password' do
    secret, = enable_two_factor!

    delete admin_two_factor_path, params: { password: 'wrong', code: ROTP::TOTP.new(secret).now }

    expect(response).to redirect_to(admin_path)
    expect(TwoFactor.enabled?).to be(true)
    expect(AuditEvent.where(action: 'auth.two_factor_disable_failed').count).to eq(1)
  end
end
