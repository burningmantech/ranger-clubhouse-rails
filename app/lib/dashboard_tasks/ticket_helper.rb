# frozen_string_literal: true

module DashboardTasks
  module TicketHelper
    module_function

    def build_tickets(facts)
      pkg = facts.ticketing_package
      return nil unless pkg

      presenter = TicketOverviewPresenter.new(pkg, nil)
      claimed = pkg.access_documents.filter { |t| t.is_using? && t.regular_ticket? } +
                pkg.gift_items.filter(&:is_using?) +
                pkg.lsd_items.filter(&:is_using?)

      OpenStruct.new(
        claimed:,
        banked_count: pkg.access_documents.count(&:is_banked?),
        qualified_count: pkg.access_documents.count { |a| a.is_qualified? && a.regular_ticket? },
        provision_items: !pkg.provisions_banked ? pkg.provision_records : nil,
        not_finished: pkg.started_at.present? && !presenter.finished?,
        lsd_waiting: pkg.lsd_items.any? && !presenter.lsd_finished?
      ).freeze
    end
  end
end
