module Admin
  class TwoFactorsController < ApplicationController
    include AdminAuthorization

    PENDING_SECRET_KEY = :pending_totp_secret

    def new
      if TwoFactor.enabled?
        redirect_to admin_path
        return
      end

      @secret = pending_secret
      @qr_data_uri = TwoFactor.qr_data_uri(@secret)
    end

    def create
      if TwoFactor.enabled?
        redirect_to admin_path
        return
      end

      secret = pending_secret
      codes = TwoFactor.enable!(secret, params[:code].to_s)

      if codes
        session.delete(PENDING_SECRET_KEY)
        AuditLogger.log(action: 'auth.two_factor_enabled', request:)
        @codes = codes
        render :recovery_codes
      else
        @secret = secret
        @qr_data_uri = TwoFactor.qr_data_uri(@secret)
        flash.now[:error] = t('two_factor.invalid_code', default: 'Invalid authentication code')
        render :new, status: :unprocessable_entity
      end
    end

    def destroy
      unless Auth.password_matches?(params[:password]) && valid_disable_code?(params[:code])
        AuditLogger.log(action: 'auth.two_factor_disable_failed', request:)
        flash[:error] = t('two_factor.disable_failed', default: 'Password or code is incorrect')
        redirect_to admin_path, status: :see_other
        return
      end

      TwoFactor.disable!
      AuditLogger.log(action: 'auth.two_factor_disabled', request:)
      flash[:success] = t('two_factor.disabled_notice', default: 'Two-factor authentication disabled')
      redirect_to admin_path, status: :see_other
    end

    private

    def pending_secret
      session[PENDING_SECRET_KEY] ||= TwoFactor.generate_secret
    end

    def valid_disable_code?(code)
      TwoFactor.verify_current(code) || TwoFactor.consume_recovery_code(code)
    end
  end
end
