# frozen_string_literal: true

RSpec.describe User, '#sidekiq?' do
  AccountAccess::ROLES.each do |membership_role|
    it "denies the job dashboard to a division #{membership_role}" do
      # Arrange
      user = build(:user, role: User::ADMIN_ROLE, membership_role:)

      # Initial Assert
      expect(user.role).to eq(User::ADMIN_ROLE)
      expect(user.membership_role).to eq(membership_role)

      # Act
      allowed = user.sidekiq?

      # Assert
      expect(allowed).to be(false)
    end
  end

  it 'keeps the job dashboard available to a platform administrator' do
    # Arrange
    user = build(:user, role: User::PLATFORM_ADMIN_ROLE)

    # Initial Assert
    expect(user).to be_platform_admin

    # Act
    allowed = user.sidekiq?

    # Assert
    expect(allowed).to be(true)
  end
end
