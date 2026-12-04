require 'rails_helper'

RSpec.describe ActionCableBroadcastJob do
  let(:account) { create(:account) }

  describe 'conversation access' do
    let(:inbox) { create(:inbox, account: account) }
    let(:admin) { create(:user, account: account, role: :administrator) }
    let(:revoked_agent) { create(:user, account: account, role: :agent) }
    let(:authorized_agent) { create(:user, account: account, role: :agent) }
    let(:conversation) { create(:conversation, account: account, inbox: inbox, access_mode: :selected_agents) }
    let(:payload) { conversation.push_event_data.merge(account_id: account.id) }

    before do
      create(:inbox_member, inbox: inbox, user: revoked_agent)
      create(:inbox_member, inbox: inbox, user: authorized_agent)
    end

    it 'revalidates conversation access when the job performs' do
      members = [revoked_agent.pubsub_token, authorized_agent.pubsub_token, admin.pubsub_token]

      create(:conversation_access_user, account: account, conversation: conversation, user: authorized_agent)

      expect(ActionCable.server).not_to receive(:broadcast).with(revoked_agent.pubsub_token, anything)
      expect(ActionCable.server).to receive(:broadcast).with(authorized_agent.pubsub_token, hash_including(event: 'conversation.updated'))
      expect(ActionCable.server).to receive(:broadcast).with(admin.pubsub_token, hash_including(event: 'conversation.updated'))

      described_class.perform_now(members, 'conversation.updated', payload, conversation.id)
    end

    it 'does not deliver a queued complete event to an agent who lost access' do
      members = [revoked_agent.pubsub_token, authorized_agent.pubsub_token, admin.pubsub_token]

      create(:conversation_access_user, account: account, conversation: conversation, user: authorized_agent)

      expect(ActionCable.server).not_to receive(:broadcast).with(revoked_agent.pubsub_token, anything)
      expect(ActionCable.server).to receive(:broadcast).with(authorized_agent.pubsub_token, anything)
      expect(ActionCable.server).to receive(:broadcast).with(admin.pubsub_token, anything)

      described_class.perform_now(members, 'conversation.updated', payload, conversation.id)
    end

    it 'does not deliver subsequent message events to a revoked agent' do
      message = create(:message, account: account, inbox: inbox, conversation: conversation)
      members = [revoked_agent.pubsub_token, authorized_agent.pubsub_token]

      create(:conversation_access_user, account: account, conversation: conversation, user: authorized_agent)

      expect(ActionCable.server).not_to receive(:broadcast).with(revoked_agent.pubsub_token, anything)
      expect(ActionCable.server).to receive(:broadcast).with(authorized_agent.pubsub_token, hash_including(event: 'message.created'))

      described_class.perform_now(members, 'message.created', message.push_event_data.merge(account_id: account.id), conversation.id)
    end
  end

  describe 'payload refresh' do
    let(:conversation) { create(:conversation, account: account) }
    let(:stale_data) { { id: conversation.display_id, account_id: account.id, status: 'open' } }

    before do
      conversation.update!(status: :resolved)
      allow(ActionCable.server).to receive(:broadcast)
    end

    it 'refreshes a conversation event with the full payload for agents and the widget payload for widget sessions' do
      described_class.perform_now(['agent-token'], Events::Types::CONVERSATION_STATUS_CHANGED, stale_data,
                                  widget_members: ['widget-token'], widget_data: stale_data)

      expect(ActionCable.server).to have_received(:broadcast).with(
        'agent-token',
        { event: Events::Types::CONVERSATION_STATUS_CHANGED, data: conversation.reload.push_event_data.merge(account_id: account.id) }
      )
      expect(ActionCable.server).to have_received(:broadcast).with(
        'widget-token',
        { event: Events::Types::CONVERSATION_STATUS_CHANGED, data: conversation.reload.widget_push_event_data.merge(account_id: account.id) }
      )
    end

    it 'sends the prebuilt payloads for events that are not refreshed' do
      widget_data = { id: 1, account_id: account.id }
      described_class.perform_now(['agent-token'], Events::Types::MESSAGE_CREATED, { id: 1, content: 'hi', account_id: account.id },
                                  widget_members: ['widget-token'], widget_data: widget_data)

      expect(ActionCable.server).to have_received(:broadcast).with(
        'agent-token', { event: Events::Types::MESSAGE_CREATED, data: { id: 1, content: 'hi', account_id: account.id } }
      )
      expect(ActionCable.server).to have_received(:broadcast).with(
        'widget-token', { event: Events::Types::MESSAGE_CREATED, data: widget_data }
      )
    end

    it 'sends widget sessions their payload when there are no agent members' do
      described_class.perform_now([], Events::Types::CONVERSATION_STATUS_CHANGED, stale_data,
                                  widget_members: ['widget-token'], widget_data: stale_data)

      expect(ActionCable.server).to have_received(:broadcast).once.with(
        'widget-token',
        { event: Events::Types::CONVERSATION_STATUS_CHANGED, data: conversation.reload.widget_push_event_data.merge(account_id: account.id) }
      )
    end
  end
end
