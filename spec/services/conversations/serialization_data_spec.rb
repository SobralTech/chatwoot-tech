require 'rails_helper'

RSpec.describe Conversations::SerializationData, type: :service do
  it 'preloads the associations the list payload reads' do
    account = create(:account)
    conversations = create_list(:conversation, 3, account: account)
    reloaded = Conversation.where(id: conversations.map(&:id)).to_a

    described_class.new(conversations: reloaded).call

    expect(reloaded).to all(satisfy { |conversation| conversation.association(:contact).loaded? })
    expect(reloaded).to all(satisfy { |conversation| conversation.association(:account_pin).loaded? })
    expect(reloaded).to all(satisfy { |conversation| conversation.association(:assignee).loaded? })
  end

  it 'does nothing for an empty page' do
    expect(described_class.new(conversations: []).call).to be_nil
  end
end
