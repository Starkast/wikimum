# frozen_string_literal: true

class User < Sequel::Model
  SESSION_LIFETIME = 30 * 24 * 60 * 60

  one_to_many :pages
  one_to_many :revision
  many_to_one :owner, class: :User

  dataset_module do
    # Not bots, which can have the same name
    def with_github_login(login)
      exclude(github_id: nil).where(Sequel.function(:lower, :login) => login.downcase)
    end
  end

  def self.in_session(id, authenticated_at)
    return unless id && authenticated_at
    return if Time.now - authenticated_at > SESSION_LIFETIME

    user = self[id]
    user if user && (user.sessions_valid_after.nil? || authenticated_at > user.sessions_valid_after)
  end

  def end_sessions
    update(sessions_valid_after: Time.now)
  end

  # Returns the credentials of the bots that were revoked
  def revoke_access
    db.transaction do
      end_sessions
      BotCredential.active.where(bot: User.where(owner: self)).all.each(&:revoke!)
    end
  end

  def before_save
    self.created_on ||= Time.now
    super
  end

  def to_s
    owner ? "#{login} (via #{owner.login})" : login
  end
end
