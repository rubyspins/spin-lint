# frozen_string_literal: true

module SpinLint
  module Strict
    # A method as written. owner is the class or module around it, "" at the top level.
    Definition = Struct.new(:owner, :name, :singleton, :visibility, :node, :extended) do
      def full_name
        if owner.empty?
          name
        else
          [owner, name].join(singleton ? "." : "#")
        end
      end

      # Ruby makes initialize private, but its parameters are what `new` takes.
      def public? = !owner.empty? && (visibility == :public || name == "initialize")
      def lines = node.location.start_line..node.location.end_line
      def calls? = holds?(Prism::CallNode)
      def yields? = holds?(Prism::YieldNode)
      def holds?(kind) = node.is_a?(Prism::DefNode) && !node.body&.breadth_first_search { |found| found.is_a?(kind) }.nil?
      def parameters = node.is_a?(Prism::DefNode) ? node.parameters : nil
    end

    # Finds the methods of a file, with their visibility.
    class Methods < Prism::Visitor
      LEVELS = %i[public protected private].freeze
      ATTRIBUTES = %i[attr_reader attr_writer attr_accessor].freeze

      attr_reader :found

      def initialize
        super
        @found = []
        @owner = []
        @singleton = false
        @visibility = :public
        @hidden = []
        @extended = []
      end

      # Methods of a private_constant are nobody's interface.
      def self.of(tree)
        finder = new
        tree.accept(finder)
        finder.hide
        finder.found
      end

      def hide
        @found.each do |method|
          method.extended = @extended.include?(method.owner)
          method.visibility = :private if @hidden.any? { |owner| method.owner == owner || method.owner.start_with?("#{owner}::") }
        end
      end

      def visit_class_node(node) = inside(node.constant_path.slice) { node.body&.accept(self) }
      def visit_module_node(node) = inside(node.constant_path.slice) { node.body&.accept(self) }
      def visit_singleton_class_node(node) = inside(nil, :singleton) { node.body&.accept(self) }

      # Name = Struct.new(:a) do ... end
      def visit_constant_write_node(node)
        block = node.value.is_a?(Prism::CallNode) && node.value.block
        return super unless block.is_a?(Prism::BlockNode)

        inside(node.name.to_s) { block.body&.accept(self) }
      end

      def visit_def_node(node)
        own = !node.receiver.nil?
        add(node.name.to_s, node, singleton: own || @singleton, visibility: own ? :public : @visibility)
      end

      def visit_call_node(node)
        return super if node.receiver

        declaration(node, node.arguments&.arguments || []) || super
      end

      private

      # nil for any other call.
      def declaration(node, list)
        case node.name
        when *LEVELS then level(node.name, list)
        when :extend then extend_self(list)
        when :private_class_method then change(list, :private, singleton: true)
        when :private_constant then @hidden.concat(names(list).map { |name| [*@owner, name].join("::") })
        when *ATTRIBUTES then attributes(node, list)
        end
      end

      def extend_self(list)
        @extended << @owner.join("::") if !@singleton && list.any?(Prism::SelfNode)
      end

      def inside(name, kind = :module)
        before = [@owner, @singleton, @visibility]
        @owner += [name] if name
        @singleton = kind == :singleton
        @visibility = :public
        yield
      ensure
        @owner, @singleton, @visibility = before
      end

      def add(name, node, singleton: @singleton, visibility: @visibility)
        @found << Definition.new(@owner.join("::"), name, singleton, visibility, node)
      end

      # `private` alone, `private :a, :b`, `private def a` and `private attr_reader :a`.
      def level(name, list)
        return @visibility = name if list.empty?

        before = @visibility
        @visibility = name
        list.each { |argument| argument.accept(self) }
        @visibility = before
        change(list, name, singleton: @singleton)
      end

      def change(list, visibility, singleton:)
        wanted = names(list) + list.grep(Prism::DefNode).map { |node| node.name.to_s }
        owner = @owner.join("::")
        @found.each do |method|
          method.visibility = visibility if method.owner == owner && method.singleton == singleton && wanted.include?(method.name)
        end
      end

      def attributes(node, list)
        names(list).each do |name|
          add(name, node) unless node.name == :attr_writer
          add("#{name}=", node) unless node.name == :attr_reader
        end
      end

      def names(list)
        list.flat_map { |node| node.is_a?(Prism::ArrayNode) ? node.elements : [node] }
          .grep(Prism::SymbolNode).map(&:unescaped)
      end
    end
  end
end
