# Single-admin authentication. Credentials live in Setting (one bcrypt hash
# and one login email); there are no user accounts.
#
# A blank hash means "not configured yet": the app then shows the first-run
# setup form and no password can authenticate, including the old admin/admin
# default that earlier versions shipped with.
class Auth
  MIN_PASSWORD_LENGTH = 8

  class Error < ArgumentError; end
  class EmailRequired < Error; end
  class InvalidEmail < Error; end
  class PasswordTooShort < Error; end
  class PasswordMismatch < Error; end

  attr_reader :hashed_id

  def initialize(admin_email, admin_password)
    return unless self.class.configured?
    return unless admin_email.to_s == Setting.admin_email.to_s
    return unless self.class.password_matches?(admin_password)

    @hashed_id = Setting.admin_hashed_password
  end

  def self.configured?
    Setting.admin_hashed_password.present?
  end

  # The bcrypt hash embeds its own salt, so there is no separate salt setting
  # to keep in sync (and no way to rotate the hash while leaving the old salt).
  def self.password_matches?(admin_password)
    return false if admin_password.blank?

    BCrypt::Password.new(Setting.admin_hashed_password) == admin_password
  rescue BCrypt::Errors::InvalidHash
    false
  end

  # Completes first-run setup. Returns the new hash so the caller can put it
  # into the session and sign the admin in immediately.
  def self.setup!(email:, password:, password_confirmation:)
    email = email.to_s.strip
    raise EmailRequired if email.blank?
    raise InvalidEmail unless email_matches_pattern?(email)
    raise PasswordTooShort if password.to_s.length < MIN_PASSWORD_LENGTH
    raise PasswordMismatch unless password == password_confirmation

    hash = BCrypt::Password.create(password).to_s

    ActiveRecord::Base.transaction do
      Setting.admin_email = email
      Setting.admin_hashed_password = hash
    end

    hash
  end

  # Changes the password, invalidating every existing admin session (the
  # session stores the hash, so a new hash no longer matches). Returns the new
  # hash so callers can refresh the current session without re-reading a value
  # that may still be cached from before the write.
  def self.change_password!(new_password)
    raise PasswordTooShort if new_password.to_s.length < MIN_PASSWORD_LENGTH

    hash = BCrypt::Password.create(new_password).to_s
    Setting.admin_hashed_password = hash
    hash
  end

  def self.email_matches_pattern?(email)
    pattern = Setting.email_pattern.presence
    return true if pattern.blank?

    Regexp.new(pattern).match?(email)
  rescue RegexpError
    # A broken pattern in settings must not make setup impossible.
    true
  end
  private_class_method :email_matches_pattern?
end
