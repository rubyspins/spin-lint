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
      RECORDS = { "Struct" => :new, "Data" => :define }.freeze

      attr_reader :found

      def initialize
        super
        @found = []
        @owner = []
        @singleton = false
        @visibility = :public
        @functions = false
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

      # class Name < Struct.new(:a)
      def visit_class_node(node)
        inside(node.constant_path.slice) do
          node.body&.accept(self)
          members(node.superclass)
        end
      end

      def visit_module_node(node) = inside(node.constant_path.slice) { node.body&.accept(self) }
      def visit_singleton_class_node(node) = inside(nil, :singleton) { node.body&.accept(self) }

      # Name = Struct.new(:a), with or without a block
      def visit_constant_write_node(node)
        value = node.value
        block = value.is_a?(Prism::CallNode) && value.block
        return super unless block.is_a?(Prism::BlockNode) || record?(value)

        inside(node.name.to_s) do
          block.body&.accept(self) if block.is_a?(Prism::BlockNode)
          members(value)
        end
      end

      def visit_alias_method_node(node) = renamed(node, [node.new_name, node.old_name].grep(Prism::SymbolNode).map(&:unescaped))

      def visit_def_node(node)
        own = !node.receiver.nil?
        return function(node) if @functions && !own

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
        else another_name(node, list)
        end
      end

      def another_name(node, list)
        case node.name
        when :alias_method then renamed(node, names(list))
        when :module_function then functions(list)
        end
      end

      def extend_self(list)
        @extended << @owner.join("::") if !@singleton && list.any?(Prism::SelfNode)
      end

      # `class ::Name` is at the top level wherever it is written.
      def inside(name, kind = :module)
        before = [@owner, @singleton, @visibility, @functions]
        @owner = name.start_with?("::") ? [name.delete_prefix("::")] : [*@owner, name] if name
        @singleton = kind == :singleton
        @visibility = :public
        @functions = false
        yield
      ensure
        @owner, @singleton, @visibility, @functions = before
      end

      # A new name is as visible as the method it stands for. One that is not in this file is taken to be public.
      def renamed(node, names)
        return true unless names.size == 2

        owner = @owner.join("::")
        old = @found.reverse.find { |method| method.owner == owner && method.singleton == @singleton && method.name == names.last }
        add(names.first, node, visibility: old ? old.visibility : :public)
      end

      # module_function makes a public method of the module and a private one for those who include it.
      def function(node)
        add(node.name.to_s, node, singleton: true, visibility: :public)
        add(node.name.to_s, node, visibility: :private)
      end

      def functions(list)
        return @functions = true if list.empty?

        list.each { |argument| argument.accept(self) }
        owner = @owner.join("::")
        chosen = @found.select { |method| method.owner == owner && !method.singleton && wanted(list).include?(method.name) }
        chosen.each do |method|
          method.visibility = :private
          add(method.name, method.node, singleton: true, visibility: :public)
        end
      end

      def record?(node)
        receiver = node.is_a?(Prism::CallNode) && node.receiver
        receiver ? RECORDS[receiver.slice.delete_prefix("::")] == node.name : false
      end

      # The readers of a Struct or a Data.
      def members(node)
        symbols(node.arguments&.arguments || []).each { |symbol| add(symbol.unescaped, symbol) } if record?(node)
      end

      def add(name, node, singleton: @singleton, visibility: @visibility)
        @found << Definition.new(@owner.join("::"), name, singleton, visibility, node)
      end

      # `private` alone, `private :a, :b`, `private def a` and `private attr_reader :a`.
      def level(name, list)
        if list.empty?
          @functions = false
          return @visibility = name
        end

        before = @visibility
        @visibility = name
        list.each { |argument| argument.accept(self) }
        @visibility = before
        change(list, name, singleton: @singleton)
      end

      def change(list, visibility, singleton:)
        chosen = wanted(list)
        owner = @owner.join("::")
        @found.each do |method|
          method.visibility = visibility if method.owner == owner && method.singleton == singleton && chosen.include?(method.name)
        end
      end

      def wanted(list) = names(list) + list.grep(Prism::DefNode).map { |node| node.name.to_s }

      def attributes(node, list)
        names(list).each do |name|
          add(name, node) unless node.name == :attr_writer
          add("#{name}=", node) unless node.name == :attr_reader
        end
      end

      def names(list) = symbols(list).map(&:unescaped)
      def symbols(list) = list.flat_map { |node| node.is_a?(Prism::ArrayNode) ? node.elements : [node] }.grep(Prism::SymbolNode)
    end
  end
end
