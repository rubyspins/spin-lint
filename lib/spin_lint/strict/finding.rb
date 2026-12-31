module SpinLint
  module Strict
    # One place where the program falls back to dynamic execution, or breaks another rule of strict mode.
    # status: error, or why it is accepted: declared, guard, unavoidable or allowed.
    Finding = Struct.new(:rule, :file, :line, :col, :end_col, :place, :name, :message, :advice, :why, :status, :node) do
      def error? = status == "error"
      # The compiler read a dynamic type for this very slot in a signature. A declared slot further up the chain excuses nothing.
      def declared? = why.first.to_h["note"].to_s.start_with?("declared:")
      def comment? = rule == "strict/invalid-comment"

      # Without the line, so that a todo file survives edits above the place.
      def key = [rule, file, place, name].join(" ")
    end

    WIDENED = %w[strict/widened-parameter strict/widened-return].freeze
    DYNAMIC_CALL = "strict/dynamic-call"

    # What to do about a widened slot, by the words in the compiler's notes. The first that fits counts.
    ADVICE = {
      /two kinds meet/ => "Different types meet here. Convert before the call, give each type its own method, or declare the type in sig/.",
      /never bound/ => "Nothing calls this with a known type. Declare it in sig/, call it from a checked entry, or remove it.",
      /= nil/ => "Give the parameter a default of its own type, or declare it in sig/.",
      /more than one definition/ => "Two methods of one owner share this name. Rename one.",
      /by construction/ => "*rest and **options take anything. Name the parameters, or declare them in sig/.",
      /empty (literal|`)|pessimistic/ => "An empty [] or {} has no element type. Declare it in sig/."
    }.freeze
    NEVER_CALLED = /never bound/
  end
end
