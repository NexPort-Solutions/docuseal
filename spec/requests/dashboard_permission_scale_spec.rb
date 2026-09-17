# frozen_string_literal: true

RSpec.describe 'Dashboard permission scaling' do
  it 'renders an unfiltered template dashboard without loading submission history' do
    # Arrange
    account = create(:account)
    author = create(:user, account:)
    member = create(:user, account:)
    member.account_access_for(account).update!(role: AccountAccess::CONTRIBUTOR_ROLE)
    template = create(:template, account:, author:, attachment_count: 0)
    create_list(:submission, 10, template:, account:, created_by_user: author)
    sql = []
    subscriber = lambda do |_name, _started, _finished, _id, payload|
      sql << payload[:sql] unless payload[:name] == 'SCHEMA'
    end
    sign_in(member)

    # Initial Assert
    expect(member.membership_role_for(account)).to eq(AccountAccess::CONTRIBUTOR_ROLE)
    expect(Submission.where(template:).count).to eq(10)

    # Act
    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      get root_path
    end

    # Assert
    expect(response).to have_http_status(:ok)
    expect(sql.grep(/FROM\s+"submissions"/i)).to be_empty
    expect(response.body).to include(template.name)
  end
end
