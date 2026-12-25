# frozen_string_literal: true

module Duckpanel
  # Shared account validation for device and server events.
  module Groups
    module_function

    def valid_type?(type)
      type.is_a?(String) && type.ascii_only? && /\A[a-z0-9_]{1,40}\z/.match?(type)
    end

    def problem(type, id, props)
      return 'invalid group type' unless valid_type?(type)
      return 'invalid group id' unless id.nil? || Validation.valid_name?(id)
      return if props.nil?
      return 'group properties must be an object' unless props.is_a?(Hash)

      Validation.check_properties(props)
    end

    def map_problem(map)
      return 'groups must be an object' unless map.is_a?(Hash)
      return 'at most five groups allowed' if map.size > 5

      map.each do |type, id|
        return 'invalid group id' if id.nil?

        reason = problem(type, id, nil)
        return reason if reason
      end
      nil
    end
  end

  # Remember one account per type alongside the device identity.
  module DeviceGroups
    def group(type, id, properties = nil)
      synchronize do
        next if @out

        reason = Groups.problem(type, id, properties)
        next warning("duckpanel: #{reason}; group ignored") if reason

        update_group(type, id&.encode('UTF-8'), properties)
      end
      nil
    end

    private

    def update_group(type, id, properties)
      groups = id ? @groups.merge(type => id) : @groups.except(type)
      reason = Groups.map_problem(groups)
      return warning("duckpanel: #{reason}; group ignored") if reason

      return if id && properties && !enqueue_group(type, id, properties, groups)

      @groups = groups
      save
    end

    def enqueue_group(type, id, properties, groups)
      fields = { '$group_type' => type, '$group_id' => id, '$set' => properties }
      enqueue('$group_set', fields, nil) do |session|
        props = merged(fields, session, groups)
        props if Validation.valid?('$group_set', props, logger: method(:warning), sdk: true)
      end
    end
  end
end
