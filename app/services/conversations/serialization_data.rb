# Preloads what the conversation list payload reads besides messages, so a page of
# conversations does not load these associations one conversation at a time.
# The messages and unread counts come from Conversations::MessageSummaryLoader.
class Conversations::SerializationData
  def initialize(conversations:)
    @conversations = conversations.to_a
  end

  def call
    return if conversations.empty?

    ActiveRecord::Associations::Preloader.new(records: conversations, associations: associations).call
  end

  private

  attr_reader :conversations

  def associations
    associations = [
      :account, :account_pin, { ai_assignee: { avatar_attachment: :blob } }, :contact_inbox, :team,
      { assignee: { avatar_attachment: :blob } },
      { contact: { avatar_attachment: :blob } }
    ]
    associations.push(:applied_sla, :sla_events) if preload_sla_associations?
    associations
  end

  def preload_sla_associations?
    Conversation.reflect_on_association(:applied_sla) && conversations.any? { |conversation| conversation.account.feature_enabled?('sla') }
  end
end
