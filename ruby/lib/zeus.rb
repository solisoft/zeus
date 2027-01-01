# frozen_string_literal: true

require "fiddle"
require "json"
# The same calls ten to twenty times as fast, in ext/zeus/native.c. The gem compiles
# it, and without it Fiddle does the work.
begin
  require "zeus/native"
rescue LoadError
  nil
end

module Zeus
  class Error < RuntimeError; end

  # Only load trusted files. Opening a library executes native code.
  def self.load(path)
    native = Handle.new(File.expand_path(path))
    return Native.open(*native.addresses, native.manifest) if defined?(Native)

    library = Object.new
    methods = library.singleton_class
    native.manifest.fetch("functions").each_with_index do |function, index|
      methods.define_method(function.fetch("name")) do |*args|
        Call.new(native).invoke(index, function, args)
      end
    end
    library
  end

  class Handle
    attr_reader :manifest, :call, :error, :free

    def initialize(path)
      @handle = Fiddle.dlopen(path)
      ptr = Fiddle::TYPE_VOIDP
      int = Fiddle::TYPE_INT32_T
      @call = bind("zeus_call", [int, ptr, ptr], int)
      @error = bind("zeus_error", [], ptr)
      @free = bind("zeus_free", [ptr], Fiddle::TYPE_VOID)
      @manifest = JSON.parse(bind("zeus_manifest", [], ptr).call.to_s)
      abi = @manifest.fetch("abi")
      raise LoadError, "unsupported Zeus ABI #{abi} in #{path}" unless [1, 2].include?(abi)
    rescue Fiddle::DLError => e
      raise LoadError, "cannot load Zeus library #{path}: #{e.message}"
    end

    def addresses
      %w[zeus_call zeus_error zeus_free].map { |name| @handle[name] }
    end

    def bind(name, args, result)
      Fiddle::Function.new(@handle[name], args, result)
    end
  end

  class Call
    # ZSlot in src/build.rs holds a 64-bit number or a pointer and a length.
    SLOT = 16
    FORMATS = { "Int" => "q", "Int32" => "l", "Int16" => "s", "Int8" => "c",
                "Float" => "d", "Float32" => "f", "Byte" => "C", "Bool" => "C" }.freeze
    WIDTHS = FORMATS.transform_values { |format| [0].pack(format).bytesize }.freeze
    RANGES = { "Byte" => 0..255, "Int8" => -128..127, "Int16" => -32768..32767,
               "Int32" => -(2**31)...2**31, "Int" => -(2**63)...2**63 }.freeze

    def initialize(native)
      @native = native
      @memory = []
      @arrays = {}.compare_by_identity
    end

    def invoke(index, function, args)
      name = "#{@native.manifest.fetch('module')}.#{function.fetch('name')}"
      params = function.fetch("params")
      unless params.length == args.length
        raise ArgumentError, "#{name} takes #{params.length} arguments, got #{args.length}"
      end

      slots = allocate_bytes([args.length, 1].max * SLOT)
      params.each_with_index { |param, i| slots[i * SLOT, SLOT] = argument(param, args[i]) }
      result = allocate_bytes(SLOT)
      status = @native.call.call(index, slots, result)
      begin
        raise Error, "#{name}: #{@native.error.call.to_s.force_encoding('UTF-8').scrub}" unless status.zero?

        receive(function["returns"], result)
      ensure
        # A failed Zeus call can still have changed earlier elements.
        @arrays.each do |value, (type, buffer, length, writes)|
          value.replace(read(type, buffer, length, value.is_a?(String))) if writes
        end
      end
    ensure
      @memory.each(&:call_free)
    end

    private

    def allocate_bytes(size)
      ptr = Fiddle::Pointer.malloc([size, 1].max, Fiddle::RUBY_FREE)
      @memory << ptr
      ptr
    end

    def number(name, type, value)
      case type
      when "Bool"
        return 1 if value.equal?(true)
        return 0 if value.equal?(false)
      when "Float", "Float32"
        return value.to_f if value.is_a?(Float) || value.is_a?(Integer)
      else
        if value.is_a?(Integer)
          raise RangeError, "`#{name}` does not fit in #{type}" unless RANGES.fetch(type).cover?(value)
          return value
        end
      end
      raise TypeError, "`#{name}` expected #{type}, got #{value.class}"
    end

    def argument(param, value)
      name, type = param.values_at("name", "type")
      if type.end_with?("[]")
        return array(name, type.delete_suffix("[]"), value, param.fetch("writes", true))
      end
      if type == "String"
        raise TypeError, "`#{name}` expected String" unless value.is_a?(String)
        bytes = value.encode("UTF-8")
        raise EncodingError, "`#{name}` is not valid UTF-8" unless bytes.valid_encoding?
        buffer = copy(bytes)
        return [buffer.to_i, bytes.bytesize].pack("Qq")
      end
      # Both scalar float types travel as doubles.
      [number(name, type, value), 0].pack(type.start_with?("Float") ? "dq" : "qq")
    end

    def copy(bytes)
      buffer = allocate_bytes(bytes.bytesize)
      buffer[0, bytes.bytesize] = bytes
      buffer
    end

    def array(name, type, value, writes)
      binary = type == "Byte" && value.is_a?(String)
      raise TypeError, "`#{name}` expected #{type}[]" unless binary || value.is_a?(Array)
      raise FrozenError, "`#{name}` must be writable" if writes && value.frozen?

      # Two arguments referring to the same array must see each other's writes.
      entry = @arrays[value]
      if entry
        raise TypeError, "same array passed as #{entry[0]}[] and #{type}[]" unless entry[0] == type
        entry[3] ||= writes
      else
        bytes = binary ? value.b : packed(name, type, value)
        entry = @arrays[value] = [type, copy(bytes), bytes.bytesize / WIDTHS.fetch(type), writes]
      end
      [entry[1].to_i, entry[2]].pack("Qq")
    end

    # Ruby converts a whole array in C, but it cuts 1.5 to 1 and 300 to a byte. So
    # the numbers are read again, and when they are not the same, each one is
    # looked at, and refused with a message if it has to be.
    def packed(name, type, value)
      format = FORMATS.fetch(type) + "*"
      # A Float32 has fewer digits than the Float that it comes from.
      exact = type == "Float32" ? "d*" : format
      begin
        bytes = value.pack(exact)
        if bytes.unpack(exact).eql?(value) || exact == "d*" && value.all? { |x| x.is_a?(Float) || x.is_a?(Integer) }
          return exact == format ? bytes : value.pack(format)
        end
      rescue StandardError
        # What is not a number has its message below.
      end
      value.map { |x| number(name, type, x) }.pack(format)
    end

    def read(type, ptr, length, binary)
      data = length.zero? ? "".b : ptr[0, length * WIDTHS.fetch(type)]
      return data if binary

      values = data.unpack(FORMATS.fetch(type) + "*")
      type == "Bool" ? values.map { |x| !x.zero? } : values
    end

    def receive(type, slot)
      return nil unless type
      return slot[0, 8].unpack1("d") if %w[Float Float32].include?(type)
      unless type == "String" || type.end_with?("[]")
        value = slot[0, 8].unpack1("q")
        return type == "Bool" ? !value.zero? : value
      end

      address, length = slot[0, SLOT].unpack("Qq")
      ptr = Fiddle::Pointer.new(address)
      begin
        return read("Byte", ptr, length, true).force_encoding("UTF-8").scrub if type == "String"

        read(type.delete_suffix("[]"), ptr, length, type == "Byte[]")
      ensure
        @native.free.call(ptr)
      end
    end
  end
  private_constant :Handle, :Call
  private_constant :Native if defined?(Native)
end
