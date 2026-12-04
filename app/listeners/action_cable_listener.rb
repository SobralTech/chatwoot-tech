module ActionCableListenerKanbanEvents
  include Events::Types

  KANBAN_EVENT_METHODS = {
    kanban_board_updated: KANBAN_BOARD_UPDATED,
    kanban_stage_created: KANBAN_STAGE_CREATED,
    kanban_stage_updated: KANBAN_STAGE_UPDATED,
    kanban_stage_deleted: KANBAN_STAGE_DELETED,
    kanban_stage_reordered: KANBAN_STAGE_REORDERED,
    kanban_card_created: KANBAN_CARD_CREATED,
    kanban_card_updated: KANBAN_CARD_UPDATED,
    kanban_card_deleted: KANBAN_CARD_DELETED,
    kanban_card_reordered: KANBAN_CARD_REORDERED
  }.freeze

  KANBAN_EVENT_METHODS.each do |method_name, event_name|
    define_method(method_name) do |event|
      broadcast_kanban_event(event, event_name)
    end
  end

  private

  def account_token(account)
    "account_#{account.id}"
  end

  def account_token_for_id(account_id)
    "account_#{account_id}"
  end

  def broadcast_kanban_event(event, event_name)
    ::ActionCableBroadcastJob.perform_later([account_token_for_id(event.data[:account_id])], event_name, event.data)
  end
end

class ActionCableListener < BaseListener # rubocop:disable Metrics/ClassLength
  include Events::Types
  include ActionCableListenerKanbanEvents

  def notification_created(event)
    notification, account, unread_count, count = extract_notification_and_account(event)
    tokens = [event.data[:notification].user.pubsub_token]
    broadcast(account, tokens, NOTIFICATION_CREATED, { notification: notification.push_event_data, unread_count: unread_count, count: count })
  end

  def notification_updated(event)
    notification, account, unread_count, count = extract_notification_and_account(event)
    tokens = [event.data[:notification].user.pubsub_token]
    broadcast(account, tokens, NOTIFICATION_UPDATED, { notification: notification.push_event_data, unread_count: unread_count, count: count })
  end

  def notification_deleted(event)
    notification_data = event.data[:notification_data]

    user = User.find_by(id: notification_data[:user_id])
    account = Account.find_by(id: notification_data[:account_id])
    return if user.blank? || account.blank?

    notification_finder = NotificationFinder.new(user, account)
    tokens = [user.pubsub_token]
    broadcast(account, tokens, NOTIFICATION_DELETED, {
                notification: { id: notification_data[:id] },
                unread_count: notification_finder.unread_count,
                count: notification_finder.count
              })
  end

  def account_cache_invalidated(event)
    account = event.data[:account]
    tokens = user_tokens(account, account.agents)

    broadcast(account, tokens, ACCOUNT_CACHE_INVALIDATED, {
                cache_keys: event.data[:cache_keys]
              })
  end

  def message_created(event)
    broadcast_message_event(event.data[:message], MESSAGE_CREATED)
  end

  def message_updated(event)
    broadcast_message_event(event.data[:message], MESSAGE_UPDATED, previous_changes: event.data[:previous_changes])
  end

  def first_reply_created(event)
    message, account = extract_message_and_account(event)

    conversation = message.conversation

    broadcast(account, inbox_user_tokens(conversation), FIRST_REPLY_CREATED, message.push_event_data, conversation: conversation)
  end

  def conversation_created(event)
    broadcast_conversation_event(event.data[:conversation], CONVERSATION_CREATED)
  end

  def conversation_bot_handoff(event)
    broadcast_to_inbox_members(event, CONVERSATION_BOT_HANDOFF)
  end

  def conversation_read(event)
    broadcast_to_inbox_members(event, CONVERSATION_READ)
  end

  def conversation_status_changed(event)
    broadcast_conversation_event(event.data[:conversation], CONVERSATION_STATUS_CHANGED)
  end

  def conversation_updated(event)
    broadcast_conversation_event(event.data[:conversation], CONVERSATION_UPDATED)
  end

  def conversation_unread_count_changed(event)
    account, inbox_members = ::Conversations::UnreadCounts::BroadcastScope.new(event).perform
    return if account.blank? || !account.feature_enabled?('conversation_unread_counts')

    tokens = user_tokens(account, inbox_members)

    broadcast(account, tokens, CONVERSATION_UNREAD_COUNT_CHANGED, {})
  end

  def conversation_typing_on(event)
    broadcast_typing_event(event, CONVERSATION_TYPING_ON)
  end

  def conversation_typing_off(event)
    broadcast_typing_event(event, CONVERSATION_TYPING_OFF)
  end

  def assignee_changed(event)
    broadcast_to_inbox_members(event, ASSIGNEE_CHANGED, automatic_assignment: automatic_assignment?(event))
  end

  def team_changed(event)
    broadcast_to_inbox_members(event, TEAM_CHANGED)
  end

  def conversation_contact_changed(event)
    broadcast_to_inbox_members(event, CONVERSATION_CONTACT_CHANGED)
  end

  def contact_created(event)
    contact, account = extract_contact_and_account(event)
    broadcast(account, [account_token(account)], CONTACT_CREATED, contact.push_event_data)
  end

  def contact_updated(event)
    contact, account = extract_contact_and_account(event)
    broadcast(account, [account_token(account)], CONTACT_UPDATED, contact.push_event_data)
  end

  def contact_merged(event)
    contact, account = extract_contact_and_account(event)
    broadcast(account, [account_token(account)], CONTACT_MERGED, contact.push_event_data)
  end

  def contact_deleted(event)
    contact_data = event.data[:contact_data]
    account = Account.find_by(id: contact_data[:account_id])
    return if account.blank?

    broadcast(account, [account_token(account)], CONTACT_DELETED, contact_data)
  end

  def conversation_mentioned(event)
    conversation, account = extract_conversation_and_account(event)
    user = event.data[:user]
    account_user = user.account_users.find_by(account: account)
    return unless ConversationPolicy.new({ user: user, account: account, account_user: account_user }, conversation).show?

    broadcast(account, [user.pubsub_token], CONVERSATION_MENTIONED, conversation.push_event_data)
  end

  def conversation_access_revoked(event)
    conversation, account = extract_conversation_and_account(event)

    broadcast(account, event.data[:tokens], CONVERSATION_ACCESS_REVOKED, { id: conversation.display_id })
  end

  private

  def broadcast_to_inbox_members(event, event_name, **metadata)
    conversation, account = extract_conversation_and_account(event)

    broadcast(account, inbox_user_tokens(conversation), event_name, conversation.push_event_data.merge(metadata), conversation: conversation)
  end

  # Model callbacks identify automatic assignment (auto-assignment or automation
  # rules) by performed_by. The V2 AssignmentService also dispatches an event with
  # user (the assigned agent, NOT the performer). Neither requires inferring
  # automation from a missing Current.user.
  def automatic_assignment?(event)
    [Inbox, AssignmentPolicy, AutomationRule].include?(event.data[:performed_by].class) || event.data[:user].present?
  end

  def broadcast_message_event(message, event_name, **extra)
    conversation = message.conversation
    widget_inboxes, client_inboxes = message_contact_inboxes(conversation, message).partition { |contact_inbox| contact_inbox.inbox.web_widget? }
    data = message.push_event_data.merge(extra)

    broadcast(conversation.account, inbox_user_tokens(conversation) + contact_tokens(client_inboxes), event_name, data,
              contact: { tokens: contact_tokens(widget_inboxes), data: message.widget_push_event_data(data) }, conversation: conversation)
  end

  def broadcast_conversation_event(conversation, event_name)
    contact_inboxes = session_contact_inboxes(conversation.contact_inbox)
    # The web widget has no handler for conversation.updated
    contact_inboxes = contact_inboxes.reject { |contact_inbox| contact_inbox.inbox.web_widget? } if event_name == CONVERSATION_UPDATED

    broadcast(conversation.account, inbox_user_tokens(conversation), event_name, conversation.push_event_data,
              contact: { tokens: contact_tokens(contact_inboxes), data: conversation.widget_push_event_data }, conversation: conversation)
  end

  def broadcast_typing_event(event, event_name)
    conversation = event.data[:conversation]
    user = event.data[:user]
    data = { conversation: conversation.push_event_data, user: user.push_event_data, is_private: event.data[:is_private] || false }

    broadcast(conversation.account, typing_user_tokens(conversation, user), event_name, data,
              contact: { tokens: contact_tokens(typing_contact_inboxes(conversation, user)),
                         data: data.merge(conversation: conversation.widget_push_event_data) },
              conversation: conversation)
  end

  def contact_tokens(contact_inboxes)
    contact_inboxes.filter_map(&:pubsub_token)
  end

  # Agents who may see the conversation: inbox membership alone is not enough once a
  # conversation restricts its access (access_mode), so every event goes through ConversationPolicy.
  def inbox_user_tokens(conversation)
    authorized_user_tokens(conversation.account, conversation)
  end

  def authorized_user_tokens(account, conversation)
    batch_context = ConversationPolicy::BatchContext.new(account, conversation)

    # Queried, not account.users, which may be a stale loaded association
    User.where(id: account.account_users.select(:user_id)).filter_map do |user|
      user_context = {
        user: user, account: account, account_user: batch_context.account_user_for(user.id), batch_context: batch_context
      }
      user.pubsub_token if ConversationPolicy.new(user_context, conversation).show?
    end
  end

  # Whoever is typing does not get their own typing event
  def typing_user_tokens(conversation, user)
    tokens = inbox_user_tokens(conversation)
    user.respond_to?(:pubsub_token) ? tokens - [user.pubsub_token] : tokens
  end

  def typing_contact_inboxes(conversation, user)
    user.is_a?(Contact) ? [] : [conversation.contact_inbox]
  end

  def user_tokens(account, agents)
    agent_tokens = agents.pluck(:pubsub_token)
    admin_tokens = account.administrators.pluck(:pubsub_token)
    (agent_tokens + admin_tokens).uniq
  end

  def message_contact_inboxes(conversation, message)
    return [] if message.private? || message.activity? || conversation.contact_inbox.nil?

    session_contact_inboxes(conversation.contact_inbox)
  end

  # A verified session also reaches the contact's other verified sessions, in any inbox that still exists
  def session_contact_inboxes(contact_inbox)
    return [contact_inbox] unless contact_inbox.hmac_verified?

    contact_inbox.contact.contact_inboxes.where(hmac_verified: true).where.associated(:inbox).includes(:inbox).to_a
  end

  # contact: { tokens:, data: } sends contact sessions their payload in the same job.
  # conversation: lets the job re-check each agent's access when it runs.
  def broadcast(account, tokens, event_name, data, contact: {}, conversation: nil) # rubocop:disable Metrics/ParameterLists
    contact_members = contact[:tokens].to_a
    return if tokens.blank? && contact_members.blank?

    contact_options = {}
    contact_options = { widget_members: contact_members.uniq, widget_data: broadcast_payload(account, contact[:data]) } if contact_members.present?
    args = [tokens.uniq, event_name, broadcast_payload(account, data)]
    args << conversation.id if conversation
    ::ActionCableBroadcastJob.perform_later(*args, **contact_options)
  end

  def broadcast_payload(account, data)
    payload = data.merge(account_id: account.id)
    # So the frondend knows who performed the action.
    # Useful in cases like conversation assignment for generating a notification with assigner name.
    payload[:performer] = Current.user&.push_event_data if Current.user.present?
    payload
  end
end

ActionCableListener.prepend_mod_with('ActionCableListener')
