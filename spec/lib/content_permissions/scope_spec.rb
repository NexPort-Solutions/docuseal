# frozen_string_literal: true

RSpec.describe ContentPermissions::Scope do
  let(:account) { create(:account) }
  let(:author) { create(:user, account:, email: 'author@example.com') }
  let(:member) { create(:user, account:, email: 'member@example.com') }
  let(:visible_template) { create(:template, account:, author:, attachment_count: 0, name: 'Visible') }
  let(:hidden_template) { create(:template, account:, author:, attachment_count: 0, name: 'Hidden') }

  before do
    member.account_access_for(account).update!(role: AccountAccess::CONTRIBUTOR_ROLE)
    create(
      :content_access,
      user: member,
      securable: hidden_template,
      template_permission: ContentAccess::NO_ACCESS_PERMISSION,
      submission_permission: ContentAccess::NO_ACCESS_PERMISSION
    )
  end

  describe 'submission permission scoping' do
    it 'uses template permissions without loading the submission history' do
      # Arrange
      visible_submission = create(:submission, :with_submitters, template: visible_template, account:,
                                                                 created_by_user: author)
      hidden_submission = create(:submission, :with_submitters, template: hidden_template, account:,
                                                                created_by_user: author)
      scope = described_class.new(member, account:)
      sql = []
      subscriber = lambda do |_name, _started, _finished, _id, payload|
        sql << payload[:sql] unless payload[:name] == 'SCHEMA'
      end

      # Initial Assert
      expect(member.membership_role_for(account)).to eq(AccountAccess::CONTRIBUTOR_ROLE)
      expect(hidden_submission.template_id).to eq(hidden_template.id)

      # Act
      template_ids = ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
        scope.readable_submission_template_ids
      end
      sql.clear
      ability = ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
        Ability.new(member, current_account: account)
      end

      # Assert
      expect(template_ids).to include(visible_template.id)
      expect(template_ids).not_to include(hidden_template.id)
      expect(sql.grep(/FROM\s+"submissions"/i)).to be_empty
      expect(ability.can?(:read, visible_submission)).to be(true)
      expect(ability.can?(:read, hidden_submission)).to be(false)
      expect(Submission.accessible_by(ability, :read)).to include(visible_submission)
      expect(Submission.accessible_by(ability, :read)).not_to include(hidden_submission)
      expect(Submitter.accessible_by(ability, :read)).to include(visible_submission.submitters.first)
      expect(Submitter.accessible_by(ability, :read)).not_to include(hidden_submission.submitters.first)
    end
  end
end
