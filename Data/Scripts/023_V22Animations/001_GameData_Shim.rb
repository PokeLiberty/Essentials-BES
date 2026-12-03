#===============================================================================
# GameData mínimo (v22) para BES.
#===============================================================================
module AnimV22Util
  def self.count_where(arr)
    n = 0
    arr.each { |x| n += 1 if yield(x) }
    return n
  end

  def self.any_where?(arr)
    arr.each { |x| return true if yield(x) }
    return false
  end

  def self.none_where?(arr)
    arr.each { |x| return false if yield(x) }
    return true
  end

  # Índice del primer elemento que cumple el bloque, o -1.
  def self.index_where(arr)
    arr.each_with_index { |x, i| return i if yield(x) }
    return -1
  end

  # ¿Empieza el texto por s? (como start_with?)
  def self.starts_with?(str, s)
    return str[0, s.length] == s
  end

  # ¿Termina el texto por s? (como end_with?)
  def self.ends_with?(str, s)
    return false if str.length < s.length
    return str[str.length - s.length, s.length] == s
  end

  # Cuenta cuántas veces aparece un carácter.
  def self.count_char(str, ch)
    return str.scan(Regexp.new(Regexp.escape(ch))).length
  end
end

module GameData
  module ClassMethodsIDNumbers
    def schema
      return self::SCHEMA
    end

    def register(hash)
      self::DATA[hash[:id]] = self.new(hash)
    end

    # Comprueba que cada valor sea de una de las clases dadas.
    # Uso: validate valor => [Clase1, Clase2]
    def validate(hash)
      hash.each_pair do |value, klasses|
        ok = false
        klasses.each { |klass| ok = true if value.is_a?(klass) }
        raise "Valor #{value.inspect} no válido (se esperaba #{klasses.inspect})." if !ok
      end
    end

    def exists?(other)
      return false if other.nil?
      validate other => [self, Integer]
      other = other.id if other.is_a?(self)
      return !self::DATA[other].nil?
    end

    def get(other)
      validate other => [self, Integer]
      return other if other.is_a?(self)
      raise "ID desconocido #{other}." unless self::DATA.has_key?(other)
      return self::DATA[other]
    end

    def try_get(other)
      return nil if other.nil?
      validate other => [self, Integer]
      return other if other.is_a?(self)
      return (self::DATA.has_key?(other)) ? self::DATA[other] : nil
    end

    def keys
      return self::DATA.keys
    end

    # Recorre los datos por número, en orden.
    def each
      sorted = self::DATA.keys.sort
      sorted.each { |key| yield self::DATA[key] }
    end

    def count
      return self::DATA.length
    end

    def save
      save_data(self::DATA, "Data/#{self::DATA_FILENAME}")
    end
  end

  module InstanceMethods
    def get_property_for_PBS(key)
      ret = nil
      if self.class::SCHEMA.include?(key) && self.respond_to?(self.class::SCHEMA[key][0])
        ret = self.send(self.class::SCHEMA[key][0])
        ret = nil if ret == false || (ret.is_a?(Array) && ret.empty?)
      end
      return ret
    end
  end
end