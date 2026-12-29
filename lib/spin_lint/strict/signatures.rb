# frozen_string_literal: true

module SpinLint
  module Strict
    # What sig/ declares, and whether it declares it dynamic: `untyped`, a union, or a type that holds one. So is a list with nils, and an
    # optional Symbol or bool: a value there is one of several kinds.
    class Signatures
      Slots = Struct.new(:positional, :named, :returns)

      def initialize(dirs)
        @methods = Hash.new { |all, key| all[key] = Slots.new([], {}, []) }
        @variables = {}
        @aliases = {}
        dirs.flat_map { |dir| Dir[File.join(dir, "**/*.rbs")] }.each { |file| read(file) }
      end

      def declared?(method) = !slots(method).nil?
      def dynamic_return?(method) = (found = slots(method)) ? found.returns.any? { |type| dynamic?(type) } : false
      def void?(method) = !slots(method).nil? && slots(method).returns.any?(RBS::Types::Bases::Void)
      def dynamic_variable?(owner, name) = dynamic?(@variables[[owner, name]])

      # RBS may leave a parameter's name out, so positional ones are found by their place.
      def dynamic_parameter?(method, name)
        found = slots(method)
        return false unless found && method.parameters

        index = positional(method.parameters).index(name.to_sym)
        types = index ? found.positional.filter_map { |list| list[index] } : found.named.fetch(name.to_s, [])
        types.any? { |type| dynamic?(type) }
      end

      private

      # `extend self` makes one method of both kinds, and sig/ may have either.
      def slots(method)
        key = [method.owner, method.name, method.singleton]
        return @methods[key] if @methods.key?(key)

        @methods.fetch([method.owner, method.name, true], nil) if method.extended && !method.singleton
      end

      def positional(parameters)
        [*parameters.requireds, *parameters.optionals, *parameters.posts, parameters.rest].compact.map do |node|
          node.name unless node.is_a?(Prism::MultiTargetNode)
        end
      end

      def read(file)
        _, _, declarations = RBS::Parser.parse_signature(File.read(file, encoding: "UTF-8"))
        declarations.each { |declaration| walk(declaration, []) }
      end

      def walk(node, owner)
        case node
        when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module
          name = [*owner, node.name.to_s.delete_prefix("::")]
          node.members.each { |member| walk(member, name) }
        when RBS::AST::Declarations::TypeAlias then @aliases[node.name.name.to_s] = node.type
        else member(node, owner.join("::"))
        end
      end

      def member(node, owner)
        case node
        when RBS::AST::Members::MethodDefinition then kinds(node.kind).each { |singleton| method(node, [owner, node.name.to_s, singleton]) }
        when RBS::AST::Members::Alias then rename(node, owner)
        when RBS::AST::Members::InstanceVariable then @variables[[owner, node.name.to_s]] = node.type
        when RBS::AST::Members::Attribute then attribute(node, owner)
        end
      end

      def kinds(kind) = { instance: [false], singleton: [true] }.fetch(kind, [false, true])

      def method(node, key)
        found = @methods[key]
        node.overloads.each do |overload|
          type = overload.method_type.type
          found.returns << type.return_type
          next if type.is_a?(RBS::Types::UntypedFunction) # (?) -> untyped

          found.positional << listed(type).map(&:type)
          named(type).each { |name, slot| (found.named[name.to_s] ||= []) << slot.type }
        end
      end

      def listed(type) = [*type.required_positionals, *type.optional_positionals, *type.trailing_positionals, *type.rest_positionals]

      def named(type)
        rest = type.rest_keywords
        named = type.required_keywords.merge(type.optional_keywords)
        rest ? named.merge(rest.name => rest) : named
      end

      def rename(node, owner)
        singleton = node.kind == :singleton
        @methods[[owner, node.new_name.to_s, singleton]] = @methods[[owner, node.old_name.to_s, singleton]]
      end

      def attribute(node, owner)
        singleton = node.kind == :singleton
        name = node.name.to_s
        @variables[[owner, "@#{name}"]] = node.type unless node.ivar_name == false
        @methods[[owner, name, singleton]].returns << node.type unless node.is_a?(RBS::AST::Members::AttrWriter)
        @methods[[owner, "#{name}=", singleton]].returns << node.type unless node.is_a?(RBS::AST::Members::AttrReader)
      end

      def dynamic?(type, seen = [])
        case type
        when RBS::Types::Bases::Any, RBS::Types::Union then true
        when RBS::Types::Alias then alias?(type.name.name.to_s, seen)
        when RBS::Types::Optional then scalar?(type.type) || dynamic?(type.type, seen)
        when nil then false
        else holds_one?(type, seen)
        end
      end

      def alias?(name, seen) = !seen.include?(name) && dynamic?(@aliases[name], [*seen, name])

      def holds_one?(type, seen) = type.each_type.any? { |inner| inner.is_a?(RBS::Types::Optional) || dynamic?(inner, seen) }

      # Neither has a nil of its own.
      def scalar?(type) = type.is_a?(RBS::Types::Bases::Bool) || (type.is_a?(RBS::Types::ClassInstance) && type.name.name == :Symbol)
    end
  end
end
