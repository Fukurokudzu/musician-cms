require 'rails_helper'

RSpec.describe 'Admin setup', type: :request do
  before { reset_admin_credentials! }

  describe 'GET /setup' do
    it 'is shown on a fresh install' do
      get setup_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Set up your admin account')
      expect(response.body).to include('admin_password_confirmation')
    end

    it 'is closed once the admin account is configured' do
      Setting.admin_hashed_password = BCrypt::Password.create('long_enough_password').to_s

      get setup_path

      expect(response).to redirect_to(sign_in_path)
    end
  end

  describe 'GET /sign_in' do
    it 'redirects to setup on a fresh install' do
      get sign_in_path

      expect(response).to redirect_to(setup_path)
    end
  end

  describe 'POST /sessions' do
    it 'does not accept the legacy default credentials on a fresh install' do
      post sessions_path, params: { admin_email: 'admin@admin', admin_password: 'admin' }

      expect(response).to redirect_to(setup_path)
      expect(Auth.configured?).to be(false)
    end
  end

  describe 'POST /setup' do
    it 'creates the admin account, signs in and records an audit event' do
      post setup_path, params: {
        admin_email: 'owner@example.com',
        admin_password: 'long_enough_password',
        admin_password_confirmation: 'long_enough_password'
      }

      expect(response).to redirect_to(admin_path)
      expect(Setting.admin_email).to eq('owner@example.com')
      expect(Auth.configured?).to be(true)
      expect(Auth.new('owner@example.com', 'long_enough_password').hashed_id).to be_present
      expect(AuditEvent.where(action: 'auth.setup_completed').count).to eq(1)

      get admin_path
      expect(response.body).to include('Security')
    end

    it 'rejects a short password and leaves the app unconfigured' do
      post setup_path, params: {
        admin_email: 'owner@example.com',
        admin_password: 'short',
        admin_password_confirmation: 'short'
      }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include('at least 8')
      expect(Auth.configured?).to be(false)
    end

    it 'rejects mismatched passwords' do
      post setup_path, params: {
        admin_email: 'owner@example.com',
        admin_password: 'long_enough_password',
        admin_password_confirmation: 'different_password'
      }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include('Passwords do not match')
      expect(Auth.configured?).to be(false)
    end

    it 'rejects a blank email' do
      post setup_path, params: {
        admin_email: '',
        admin_password: 'long_enough_password',
        admin_password_confirmation: 'long_enough_password'
      }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include('Email is required')
      expect(Auth.configured?).to be(false)
    end

    it 'does nothing once the account is configured' do
      Setting.admin_hashed_password = BCrypt::Password.create('long_enough_password').to_s
      previous_hash = Setting.admin_hashed_password

      post setup_path, params: {
        admin_email: 'attacker@example.com',
        admin_password: 'another_long_password',
        admin_password_confirmation: 'another_long_password'
      }

      expect(response).to redirect_to(sign_in_path)
      expect(Setting.admin_hashed_password).to eq(previous_hash)
    end
  end

  describe 'admin area on a fresh install' do
    it 'redirects to setup instead of rendering a login form' do
      get admin_path

      expect(response).to redirect_to(setup_path)
    end
  end
end
