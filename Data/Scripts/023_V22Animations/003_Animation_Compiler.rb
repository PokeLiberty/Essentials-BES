#===============================================================================
# PBS compiler for animations (v22 004_Compiler_CompileAnimations.rb) -> Data/animations.dat.
#===============================================================================
module AnimV22Compiler
  @emitter_only_properties = []

  #-----------------------------------------------------------------------------
  # Lista recursiva de archivos .txt dentro de un directorio (sin Dir.all).
  #-----------------------------------------------------------------------------
  def self.list_txt_files(dir, out = [])
    return out if !FileTest.directory?(dir)
    Dir.entries(dir).sort.each do |entry|
      next if entry == "." || entry == ".."
      path = dir + "/" + entry
      if FileTest.directory?(path)
        list_txt_files(path, out)
      elsif AnimV22Util.ends_with?(entry, ".txt")
        out.push(path)
      end
    end
    return out
  end

  def self.get_pbs_files_to_compile
    return list_txt_files("PBS/Animations")
  end

  #-----------------------------------------------------------------------------
  # Separación de valores CSV (igual que v22: comillas con \" y comas).
  #-----------------------------------------------------------------------------
  def self.split_csv_line(string)
    values = string.split(",")
    (0...values.length).each do |i|
      value = values[i]
      next if !value || value.empty?
      quote_count = AnimV22Util.count_char(value, "\"")
      if quote_count != 0
        (i...(values.length - 1)).each do |j|
          quote_count = AnimV22Util.count_char(values[i], "\"")
          if quote_count == 2 && AnimV22Util.starts_with?(value, "\\\"") && AnimV22Util.ends_with?(values[i], "\\\"")
            values[i] = values[i][2..-3]
            break
          elsif quote_count % 2 == 0
            break
          end
          values[i] += "," + values[j + 1]
          values[j + 1] = nil
        end
        if quote_count != 2
          if AnimV22Util.count_char(value, "\"") == 2 && AnimV22Util.starts_with?(value, "\\\"") && AnimV22Util.ends_with?(value, "\\\"")
            values[i] = values[i][2..-3]
          end
        end
      end
      values[i].strip! if values[i]
    end
    values.compact!
    return values
  end

  def self.blank?(value)
    return value.nil? || value.empty?
  end

  #-----------------------------------------------------------------------------
  # Convierte un valor de texto según su código de esquema.
  #-----------------------------------------------------------------------------
  def self.cast_csv_value(value, code, enumer = nil)
    case code.downcase
    when "i"
      if !value || !value[/^\-?\d+$/]
        raise "El campo '#{value}' no es un entero.\r\n" + FileLineData.linereport
      end
      return value.to_i
    when "u"
      if !value || !value[/^\d+$/]
        raise "El campo '#{value}' no es un entero positivo o 0.\r\n" + FileLineData.linereport
      end
      return value.to_i
    when "v"
      if !value || !value[/^\d+$/]
        raise "El campo '#{value}' no es un entero positivo.\r\n" + FileLineData.linereport
      end
      if value.to_i == 0
        raise "El campo '#{value}' debe ser mayor que 0.\r\n" + FileLineData.linereport
      end
      return value.to_i
    when "x"
      if !value || !value[/^[A-F0-9]+$/i]
        raise "El campo '#{value}' no es un número hexadecimal.\r\n" + FileLineData.linereport
      end
      return value.hex
    when "f"
      if !value || !value[/^\-?\d*\.?\d*$/]
        raise "El campo '#{value}' no es un número.\r\n" + FileLineData.linereport
      end
      return value.to_f
    when "b"
      return true if value && value[/^(?:1|TRUE|YES|Y)$/i]
      return false if value && value[/^(?:0|FALSE|NO|N)$/i]
      raise "El campo '#{value}' no es booleano (true, false, 1, 0).\r\n" + FileLineData.linereport
    when "n"
      if !value || !value[/^(?![0-9])\w+$/]
        raise "El campo '#{value}' solo puede tener letras, números y _,\r\nsin empezar por número.\r\n" + FileLineData.linereport
      end
    when "s", "q"
      # Texto tal cual
    when "m"
      if !value || !value[/^(?![0-9])\w+$/]
        raise "El campo '#{value}' solo puede tener letras, números y _,\r\nsin empezar por número.\r\n" + FileLineData.linereport
      end
      return value.to_sym
    when "e"
      return check_enum_field(value, enumer)
    end
    return value
  end

  # Valida un valor contra una enumeración (Hash, Array o Module).
  def self.check_enum_field(ret, enumer)
    case enumer
    when Hash
      value = (blank?(ret)) ? nil : enumer[ret]
      if value.nil?
        raise "Valor '#{ret}' no válido (se esperaba uno de: #{enumer.keys.inspect}).\r\n" + FileLineData.linereport
      end
      return value
    when Array
      idx = (blank?(ret)) ? -1 : AnimV22Util.index_where(enumer) { |item| ret == item }
      if idx < 0
        raise "Valor '#{ret}' no válido (se esperaba uno de: #{enumer.inspect}).\r\n" + FileLineData.linereport
      end
      return idx
    end
    raise "Tipo de enumeración no soportado en las animaciones.\r\n" + FileLineData.linereport
  end

  #-----------------------------------------------------------------------------
  # Convierte una línea completa usando un esquema [nombre, codigos, enums...].
  # Mismo comportamiento que get_csv_record de v22.
  #-----------------------------------------------------------------------------
  def self.get_csv_record(rec, schema)
    ret = []
    repeat = false
    start = 0
    schema_length = schema[1].length
    case schema[1][0, 1]
    when "*"
      repeat = true
      start = 1
    when "^"
      start = 1
      schema_length -= 1
    end
    subarrays = repeat && schema[1].length - start > 1
    values = split_csv_line(rec)
    idx = -1
    loop do
      record = []
      (start...schema[1].length).each do |i|
        idx += 1
        sche = schema[1][i, 1]
        if sche[/[A-Z]/]
          if blank?(values[idx])
            record.push(nil)
            next
          end
        end
        if sche.downcase == "q"
          record.push(rec)
          idx = values.length
          break
        else
          record.push(cast_csv_value(values[idx], sche, schema[2 + i - start]))
        end
      end
      if !record.empty?
        if subarrays
          ret.push(record)
        else
          ret.concat(record)
        end
      end
      break if !repeat || idx >= values.length - 1
    end
    return (!repeat && schema_length == 1) ? ret[0] : ret
  end

  #-----------------------------------------------------------------------------
  # Validación (copiada de v22, con auxiliares compatibles con 1.8.1).
  #-----------------------------------------------------------------------------
    def self.validate_compiled_animation(hash)
      # Split anim_type, move/common_name, version into their own values
      hash[:type] = hash[:id][0]
      hash[:move] = hash[:id][1]
      hash[:version] = hash[:id][2] || 0
      # Ensure there is at most one each of "User", "Target" and "SE" particles
      ["User", "Target", "SE"].each do |type|
        next if AnimV22Util.count_where(hash[:particles]) { |particle| particle[:name] == type } <= 1
        raise _INTL("Animation has more than 1 \"{1}\" particle, which isn't allowed.", type) + "\n" + FileLineData.linereport
      end
      # Ensure there is no "User" particle if "NoUser" is set
      if AnimV22Util.any_where?(hash[:particles]) { |particle| particle[:name] == "User" } && hash[:no_user]
        raise _INTL("Can't define a \"User\" particle and also set property \"NoUser\" to true.") + "\n" + FileLineData.linereport
      end
      # Ensure there is no "Target" particle if "NoTarget" is set
      if AnimV22Util.any_where?(hash[:particles]) { |particle| particle[:name] == "Target" } && hash[:no_target]
        raise _INTL("Can't define a \"Target\" particle and also set property \"NoTarget\" to true.") + "\n" + FileLineData.linereport
      end
      # Create "User", "Target" and "SE" particles if they don't exist but should
      if AnimV22Util.none_where?(hash[:particles]) { |particle| particle[:name] == "User" } && !hash[:no_user]
        hash[:particles].push({:name => "User"})
      end
      if AnimV22Util.none_where?(hash[:particles]) { |particle| particle[:name] == "Target" } && !hash[:no_target]
        hash[:particles].push({:name => "Target"})
      end
      if AnimV22Util.none_where?(hash[:particles]) { |particle| particle[:name] == "SE" }
        hash[:particles].push({:name => "SE"})
      end
      if @emitter_only_properties.empty?
        GameData::Animation::EMITTER_PROPERTY_GROUPS.each_pair do |group, vals|
          vals.each do |property|
            @emitter_only_properties.push(property) if !(GameData::Animation::PROPERTY_GROUPS[group] || []).include?(property)
          end
        end
      end
      # Go through each particle in turn
      hash[:particles].each do |particle|
        # Ensure the second layer-exclusive commands are only on particles with one
        if !particle[:second_layer]
          particle.each_key do |property|
            next if !GameData::Animation::SECOND_LAYER_PROPERTIES.include?(property)
            raise _INTL("Particle \"{1}\" doesn't have a second layer but has a second layer command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        # Ensure the emitter-exclusive commands are only on emitter particles
        if !particle[:emitter_type] || particle[:emitter_type] == :none
          particle.each_key do |property|
            next if !@emitter_only_properties.include?(property)
            raise _INTL("Particle \"{1}\" isn't an emitter but has an emitter-only command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        # Ensure the particle's coordinate system is correct
        if particle[:polar_coordinates]
          if particle[:x] || particle[:y]
            raise _INTL("Particle \"{1}\" uses polar coordinates but has an X/Y command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        else
          if particle[:r] || particle[:theta]
            raise _INTL("Particle \"{1}\" doesn't use polar coordinates but has an R/Theta command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        if particle[:emitter_position_polar_coordinates]
          if particle[:emitter_x] || particle[:emitter_y]
            raise _INTL("Emitter \"{1}\" uses position polar coordinates but has an EmitterX/EmitterY command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        else
          if particle[:emitter_r] || particle[:emitter_theta]
            raise _INTL("Emitter \"{1}\" doesn't use position polar coordinates but has an EmitterR/EmitterTheta command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        if particle[:emitter_spawn_polar_coordinates]
          if particle[:spawn_x] || particle[:spawn_x_range] ||
             particle[:spawn_y] || particle[:spawn_y_range] ||
             particle[:spawn_x_offset] || particle[:spawn_x_multiplier] ||
             particle[:spawn_y_offset] || particle[:spawn_y_multiplier]
            raise _INTL("Emitter \"{1}\" uses spawn polar coordinates but has a Spawn X/Y command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        else
          if particle[:spawn_r] || particle[:spawn_r_range] ||
             particle[:spawn_theta] || particle[:spawn_theta_range] ||
             particle[:spawn_r_offset] || particle[:spawn_r_multiplier] ||
             particle[:spawn_theta_offset]
            raise _INTL("Emitter \"{1}\" doesn't use spawn polar coordinates but has a Spawn R/Theta command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        # Ensure the "Play"-type commands are exclusive to the "SE" particle, and
        # that the "SE" particle has no other commands
        if particle[:name] == "SE"
          particle.each_key do |property|
            next if [:name, :se, :user_cry, :target_cry].include?(property)
            raise _INTL("Particle \"{1}\" has a command that isn't a \"Play\"-type command.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        else
          if particle[:se]
            raise _INTL("Particle \"{1}\" has a \"Play\" command but shouldn't.",
                        particle[:name]) + "\n" + FileLineData.linereport
          elsif particle[:user_cry]
            raise _INTL("Particle \"{1}\" has a \"PlayUserCry\" command but shouldn't.",
                        particle[:name]) + "\n" + FileLineData.linereport
          elsif particle[:target_cry]
            raise _INTL("Particle \"{1}\" has a \"PlayTargetCry\" command but shouldn't.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        # Ensure all particles have a default focus if not given
        if !particle[:focus] && particle[:name] != "SE"
          case particle[:name]
          when "User"   then particle[:focus] = :user
          when "Target" then particle[:focus] = :target
          else               particle[:focus] = GameData::Animation::PARTICLE_DEFAULT_VALUES[:focus]
          end
        end
        # Ensure user/target particles have a default graphic if not given
        if !particle[:graphic] && particle[:name] != "SE"
          case particle[:name]
          when "User"   then particle[:graphic] = "USER"
          when "Target" then particle[:graphic] = "TARGET"
          end
        end
        # If the animation doesn't involve a user, ensure that particles don't
        # have a focus/graphic that involves a user, and that the animation
        # doesn't play a user's cry
        if hash[:no_user]
          if GameData::Animation::FOCUS_TYPES_WITH_USER.include?(particle[:focus])
            raise _INTL("Particle \"{1}\" can't have a \"Focus\" that involves a user if property \"NoUser\" is set to true.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
          if ["USER", "USER_OPP", "USER_FRONT", "USER_BACK"].include?(particle[:graphic])
            raise _INTL("Particle \"{1}\" can't have a \"Graphic\" that involves a user if property \"NoUser\" is set to true.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
          if particle[:name] == "SE" && particle[:user_cry] && !particle[:user_cry].empty?
            raise _INTL("Animation can't play the user's cry if property \"NoUser\" is set to true.") + "\n" + FileLineData.linereport
          end
        end
        # If the animation doesn't involve a target, ensure that particles don't
        # have a focus/graphic that involves a target, and that the animation
        # doesn't play a target's cry
        if hash[:no_target]
          if GameData::Animation::FOCUS_TYPES_WITH_TARGET.include?(particle[:focus])
            raise _INTL("Particle \"{1}\" can't have a \"Focus\" that involves a target if property \"NoTarget\" is set to true.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
          if ["TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"].include?(particle[:graphic])
            raise _INTL("Particle \"{1}\" can't have a \"Graphic\" that involves a target if property \"NoTarget\" is set to true.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
          if particle[:name] == "SE" && particle[:target_cry] && !particle[:target_cry].empty?
            raise _INTL("Animation can't play the target's cry if property \"NoTarget\" is set to true.") + "\n" + FileLineData.linereport
          end
        end
        # Ensure that none of the particle's "alter something if focus is a
        # battler on the foe's side" properties are set if the particle doesn't
        # have such a focus
        if GameData::Animation::FOCUS_TYPES_WITH_USER_AND_TARGET.include?(particle[:focus]) ||
           (GameData::Animation::FOCUS_TYPES_OF_SCREEN.include?(particle[:focus]) && hash[:no_user])
          if particle[:foe_invert_x]
            raise _INTL("Particle \"{1}\" can't set \"FoeInvertX\" if its focus isn't exactly 1 thing.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
          if particle[:foe_invert_y]
            raise _INTL("Particle \"{1}\" can't set \"FoeInvertY\" if its focus isn't exactly 1 thing.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
          if particle[:foe_flip]
            raise _INTL("Particle \"{1}\" can't set \"FoeFlip\" if its focus isn't exactly 1 thing.",
                        particle[:name]) + "\n" + FileLineData.linereport
          end
        end
        # Ensure that the particle isn't a tiled graphic if it is an emitter or
        # has a non-screen focus
        if particle[:tiled_graphic] && ((particle[:emitter_type] || :none) != :none ||
           !GameData::Animation::FOCUS_TYPES_OF_SCREEN.include?(particle[:focus]))
          raise _INTL("Particle \"{1}\" can't can't set \"TiledGraphic\" if it is an emitter or has a non-screen focus.",
                      particle[:name]) + "\n" + FileLineData.linereport
        end
        # Ensure that a particle with a user's/target's graphic doesn't have any
        # :frame commands
        if !["User", "Target", "SE"].include?(particle[:name]) &&
           ["USER", "USER_OPP", "USER_FRONT", "USER_BACK",
            "TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"].include?(particle[:graphic]) &&
           particle[:frame] && !particle[:frame].empty?
          raise _INTL("Particle \"{1}\" can't have any \"Frame\" commands if its graphic is a Pokémon's sprite.",
                      particle[:name]) + "\n" + FileLineData.linereport
        end
        # Ensure that the same SE isn't played twice in the same frame
        if particle[:name] == "SE"
          [:se, :user_cry, :target_cry].each do |property|
            next if !particle[property]
            files_played = []
            particle[property].each do |play|
              files_played[play[0]] ||= []
              if files_played[play[0]].include?(play[1])
                case property
                when :se
                  raise _INTL("SE \"{1}\" should not play twice in the same frame ({2}).", play[1], play[0]) + "\n" + FileLineData.linereport
                when :user_cry
                  raise _INTL("User's cry should not play twice in the same frame ({1}).", play[0]) + "\n" + FileLineData.linereport
                when :target_cry
                  raise _INTL("Target's cry should not play twice in the same frame ({1}).", play[0]) + "\n" + FileLineData.linereport
                end
              end
              files_played[play[0]].push(play[1])
            end
          end
        end
        # Convert all "SetXYZ" particle commands to "MoveXYZ" by giving them a
        # duration of 0 (even ones that can't have a "MoveXYZ" command)
        GameData::Animation::PARTICLE_KEYFRAME_DEFAULT_VALUES.each_key do |prop|
          next if !particle[prop]
          particle[prop].each do |cmd|
            cmd.insert(1, 0) if cmd.length == 2 || particle[:name] == "SE"
            # Give default interpolation value of :linear to any "MoveXYZ" command
            # that doesn't have one already
            cmd.push(:linear) if cmd[1] > 0 && cmd.length < 4
          end
        end
        # Sort each particle's commands by their keyframe and duration
        particle.each_key do |key|
          next if !particle[key].is_a?(Array)
          particle[key].sort! { |a, b| (a[0] == b[0]) ? (a[1] == b[1]) ? 0 : a[1] <=> b[1] : a[0] <=> b[0] }
          next if particle[:name] == "SE"
          # Check for any overlapping particle commands
          last_frame = -1
          last_set_frame = -1
          particle[key].each do |cmd|
            if last_frame > cmd[0]
              raise _INTL("Animation has overlapping commands for the {1} property.",
                          key.to_s.capitalize) + "\n" + FileLineData.linereport
            end
            if cmd[1] == 0 && last_set_frame >= cmd[0]
              raise _INTL("Animation has multiple \"Set\" commands in the same keyframe for the {1} property.",
                          key.to_s.capitalize) + "\n" + FileLineData.linereport
            end
            last_frame = cmd[0] + cmd[1]
            last_set_frame = cmd[0] if cmd[1] == 0
          end
        end
        # Ensure valid values for "SetBlending" commands
        (particle[:blending] || []).each do |blend|
          next if blend[2] <= 2
          raise _INTL("Invalid blend value: {1} (must be 0, 1 or 2).\n{2}",
                      blend[2], FileLineData.linereport)
        end
      end
    end

  #-----------------------------------------------------------------------------
  # Compilación de todos los archivos PBS de animaciones.
  #-----------------------------------------------------------------------------
  def self.compile_animations(*paths)
    GameData::Animation::DATA.clear
    schema = GameData::Animation.schema
    sub_schema = GameData::Animation.sub_schema
    idx = 0
    paths.each do |path|
      file_name = path.sub(/^PBS\/Animations\//, "").sub(/\.txt$/, "")
      data_hash = nil
      current_particle = nil
      section_name = nil
      section_line = nil
      pbCompilerEachPreppedLine(path) do |line, line_no|
        idx += 1
        FileLineData.setSection(section_name, nil, section_line)
        if line[/^\s*\[\s*(.+)\s*\]\s*$/]
          # Nueva sección [tipo, movimiento(, versión)]
          section_name = $~[1]
          section_line = line
          if data_hash
            validate_compiled_animation(data_hash)
            GameData::Animation.register(data_hash)
          end
          FileLineData.setSection(section_name, nil, section_line)
          data_hash = { :pbs_path => file_name }
          data_hash[schema["SectionName"][0]] = get_csv_record(section_name.clone, schema["SectionName"])
          data_hash[schema["Particle"][0]] = []
          current_particle = nil
        elsif line[/^\s*<\s*(.+)\s*>\s*$/]
          # Nueva partícula <nombre>
          value = get_csv_record($~[1], schema["Particle"])
          current_particle = { :name => value }
          data_hash[schema["Particle"][0]].push(current_particle)
        elsif line[/^\s*(\w+)\s*=\s*(.*)$/]
          if !data_hash
            raise "Se esperaba una sección al inicio del archivo.\r\n" + FileLineData.linereport
          end
          key = $~[1]
          if schema[key]
            value = get_csv_record($~[2], schema[key])
            value = nil if value.is_a?(Array) && value.empty?
            if schema[key][1][0, 1] == "^"
              data_hash[schema[key][0]] ||= []
              data_hash[schema[key][0]].push(value) if value
            else
              data_hash[schema[key][0]] = value
            end
          elsif sub_schema[key]
            if !current_particle
              raise "La partícula todavía no está definida.\r\n" + FileLineData.linereport
            end
            value = get_csv_record($~[2], sub_schema[key])
            value = nil if value.is_a?(Array) && value.empty?
            if sub_schema[key][1][0, 1] == "^"
              current_particle[sub_schema[key][0]] ||= []
              current_particle[sub_schema[key][0]].push(value) if value
            else
              current_particle[sub_schema[key][0]] = value
            end
          end
        end
      end
      if data_hash
        FileLineData.setSection(section_name, nil, section_line)
        validate_compiled_animation(data_hash)
        GameData::Animation.register(data_hash)
      end
    end
    GameData::Animation.save
  end

  # Escribe un registro de la última compilación para diagnóstico.
  def self.write_log(lines)
    begin
      File.open("Data/animations_compile_log.txt", "wb") do |f|
        lines.each { |l| f.write(l + "\r\n") }
      end
    rescue
    end
  end

  # Punto de entrada: compila todo PBS/Animations a Data/animations.dat.
  # Siempre escribe Data/animations.dat (aunque esté vacío) y un registro.
  def self.compile_all
    log = []
    log.push("Compilacion de animaciones v22: " + Time.now.to_s)
    log.push("PBS/Animations existe: " + FileTest.directory?("PBS/Animations").to_s)
    files = get_pbs_files_to_compile
    log.push("Archivos .txt encontrados: " + files.length.to_s)
    begin
      if files.empty?
        GameData::Animation::DATA.clear
      else
        compile_animations(*files)
      end
      GameData::Animation.save
      log.push("Animaciones compiladas: " + GameData::Animation::DATA.size.to_s)
      log.push("Data/animations.dat escrito.")
    rescue => e
      log.push("ERROR: " + e.message.to_s)
      write_log(log)
      raise
    end
    write_log(log)
  end
end

# Gancho para el compilador de BES (llamar desde la compilación general).
def pbCompileAnimationsV22
  AnimV22Compiler.compile_all
end
