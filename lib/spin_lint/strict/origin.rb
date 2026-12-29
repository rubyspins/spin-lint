# frozen_string_literal: true

module SpinLint
  module Strict
    # Whether a value comes from something that sig/ declares dynamic. The compiler doesn't say, so it is followed in the source, inside
    # one method. What can't be followed counts as an accident.
    class Origin
      READS = %i[[] fetch first last dig].freeze
      UNNAMED = [Prism::MultiTargetNode, Prism::ImplicitRestNode, Prism::NoKeywordsParameterNode, Prism::ForwardingParameterNode].freeze

      def initialize(method, signatures, methods)
        @method = method
        @signatures = signatures
        @methods = methods
        @nodes = method.node.breadth_first_search_all { |node| binding?(node) }
        @open = []
      end

      def declared?(node)
        case node
        when Prism::LocalVariableReadNode then local?(node)
        when Prism::InstanceVariableReadNode then @signatures.dynamic_variable?(@method.owner, node.name.to_s)
        when Prism::CallNode then call?(node)
        when Prism::ParenthesesNode then node.body.is_a?(Prism::StatementsNode) && node.body.body.one? && declared?(node.body.body.first)
        else false
        end
      end

      private

      def binding?(node) = node.is_a?(Prism::BlockNode) || node.class.name.match?(/::LocalVariable\w*(Write|Target)Node\z/)

      # Bound once: a parameter that nothing writes to, a block's parameter, or a variable with one value.
      def local?(node)
        name = node.name
        bound = @nodes.select { |found| binds?(found, name) }
        return bound.empty? && @signatures.dynamic_parameter?(@method, name) if parameters.include?(name)
        return false if @open.include?(name) || !bound.one?

        following(name) { declared?(source_of(bound.first)) }
      end

      def binds?(node, name) = node.is_a?(Prism::BlockNode) ? block_parameters(node).include?(name) : node.name == name

      # nil for a target of `a, b = list`.
      def source_of(binding)
        return iterated(binding) if binding.is_a?(Prism::BlockNode)

        binding.value if binding.is_a?(Prism::LocalVariableWriteNode)
      end

      def following(name)
        @open << name
        yield
      ensure
        @open.pop
      end

      def call?(node)
        receiver = node.receiver
        return READS.include?(node.name) && declared?(receiver) unless receiver.nil? || receiver.is_a?(Prism::SelfNode)

        method = @methods.find { |found| found.owner == @method.owner && found.singleton == @method.singleton && found.name == node.name.to_s }
        !method.nil? && @signatures.dynamic_return?(method)
      end

      # `list.each { |item| ... }`: the item is as declared as the list.
      def iterated(block)
        location = block.location
        call = @method.node.breadth_first_search_all { |node| node.is_a?(Prism::CallNode) && node.block&.location == location }.first
        call&.receiver
      end

      def block_parameters(block)
        list = block.parameters
        list.is_a?(Prism::BlockParametersNode) ? names(list.parameters) : []
      end

      def parameters = names(@method.parameters)

      def names(node)
        return [] unless node

        [*node.requireds, *node.optionals, *node.posts, node.rest, *node.keywords, node.keyword_rest, node.block].compact
          .reject { |found| UNNAMED.include?(found.class) }.map(&:name)
      end
    end
  end
end
