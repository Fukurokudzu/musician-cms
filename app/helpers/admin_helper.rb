module AdminHelper
  # Auth events shown in the System tab's "Recent sign-ins" block. This is the
  # login-alert feature without e-mail: the data already exists in the audit
  # log, and the block is one query plus (at most) a few GeoIP lookups.
  RECENT_AUTH_ACTIONS = %w[
    auth.sign_in
    auth.sign_in_failed
    auth.setup_completed
    auth.two_factor_success
    auth.two_factor_failed
    auth.recovery_code_used
  ].freeze

  AUTH_EVENT_LABELS = {
    'auth.sign_in' => 'success',
    'auth.sign_in_failed' => 'failed',
    'auth.setup_completed' => 'setup',
    'auth.two_factor_success' => 'two_factor_success',
    'auth.two_factor_failed' => 'two_factor_failed',
    'auth.recovery_code_used' => 'recovery_code'
  }.freeze

  def recent_auth_events(limit: 5)
    @recent_auth_events ||= AuditEvent.where(action: RECENT_AUTH_ACTIONS).recent.limit(limit).to_a
  end

  def auth_event_label(action)
    key = AUTH_EVENT_LABELS.fetch(action, 'failed')
    t("admin.system.auth.events.#{key}", default: key.humanize)
  end

  def auth_event_country(event)
    GeoIp.lookup(event.ip_address)&.country_name
  end
end
