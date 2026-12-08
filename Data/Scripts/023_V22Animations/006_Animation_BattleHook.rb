#===============================================================================
# Battle hook: pbAnimation / pbCommonAnimation with v22 fallback to BES frames, and mask emulation.
#===============================================================================
module AnimV22Config
  # true: usa animaciones v22 cuando existan.
  # false: vuelve a usar solo las animaciones de fotogramas de BES.
  ENABLED = true

  # Profundidad máxima del battler durante la animación. BES dibuja la interfaz
  # por encima de 40 (barras de equipo, cajas de datos y ventanas de comando, en 100),
  # así que el battler no debe subir de ahí.
  BATTLER_MAX_Z = 39


  # Spanish: ventanas que se ocultan durante la animacion. Vacia: el limite de profundidad basta.
  HIDE_WINDOWS = []
end

module AnimV22Battle
  # Nombre interno del movimiento (p. ej. "STRUGGLE"), que es como v22 los indexa.
  def self.move_name(moveid)
    name = nil
    begin
      name = getConstantName(PBMoves, moveid)
    rescue
      name = nil
    end
    return name ? name.to_s : nil
  end

  # Busca la animación nueva de un movimiento, igual que v22:
  # - primero con la versión (número de golpe), luego con la 0;
  # - si el usuario está en el bando rival, prefiere las animaciones "oppmove".
  def self.find(moveid, hitnum, user_index)
    name = move_name(moveid)
    return nil if !name
    opposing = ((user_index.to_i & 1) == 1)
    versions = [hitnum.to_i]
    versions.push(0) if hitnum.to_i != 0
    versions.each do |version|
      preferred = []
      backup = []
      GameData::Animation.each do |anim|
        next if !anim.move_animation? || anim.ignore
        next if anim.move != name
        next if anim.version != version
        if opposing
          (anim.opposing_animation?) ? preferred.push(anim) : backup.push(anim)
        else
          (!anim.opposing_animation?) ? preferred.push(anim) : backup.push(anim)
        end
      end
      found = preferred.first || backup.first
      return found if found
    end
    return nil
  end

  # Registro de la batalla: qué se reprodujo y, si falla, el rastro del error.
  def self.log_battle(moveid, text, backtrace)
    return unless $DEBUG
    begin
      File.open("Data/animations_battle_error.txt", "ab") do |f|
        f.write("#{Time.now} movimiento #{moveid}: #{text}\r\n")
        if backtrace
          backtrace[0, 6].each { |line| f.write("    #{line}\r\n") }
        end
      end
    rescue
    end
  end

  # Mantiene el battler por debajo de la interfaz durante la animación.
  def self.cap_z(sprite)
    return if !sprite || !sprite.respond_to?(:z) || !sprite.respond_to?(:z=)
    sprite.z = AnimV22Config::BATTLER_MAX_Z if sprite.z > AnimV22Config::BATTLER_MAX_Z
  end

  # Holder reutilizable para calcular la z de v22 sin crear clases en cada frame.
  ZHolder = Struct.new(:z)

  # Calcula la z en unidades v22 usando la misma función que el reproductor.
  # Para foco en par (p. ej. UserAndTarget), apply_z_focus_to_sprite interpola
  # la z entre el usuario y el objetivo según el valor de la partícula.
  def self.v22_z_for(ps, uidx, owner_idx, priority)
    # Para focos en par (UserAndTarget) hace falta el índice del objetivo real;
    # owner_idx es el del usuario y dejaría ambos extremos iguales.
    tidx = ps.respond_to?(:target_index) ? ps.target_index : nil
    tidx = owner_idx if !tidx || tidx < 0
    focus = AnimationPlayer::Helper.get_z_focus({ :focus => ps.focus_kind }, uidx, tidx)
    holder = ZHolder.new(0)
    AnimationPlayer::Helper.apply_z_focus_to_sprite(holder, priority, focus)
    return holder.z
  end

  # Pasos de BES a partir de la diferencia en unidades v22 (100 unidades = 1 paso).
  # Redondear hacia el más cercano convierte Z -1 (p. ej. Circle, detrás del usuario)
  # en 0 pasos, es decir, el mismo z que el battler; y al crearse después, se dibuja encima.
  # Por eso cualquier diferencia no nula da como mínimo 1 paso en su dirección.
  def self.z_steps(diff)
    return 0 if diff == 0
    return (diff > 0) ? (diff / 100.0).ceil : (diff / 100.0).floor
  end

  # Referencia para partículas de pantalla (foreground/midground/background): el battler
  # con mayor z en v22 y su z real en BES. Así quedan por encima de todos los battlers.
  def self.battler_ref(scene)
    best_v22 = nil
    best_z = nil
    (0..3).each do |i|
      sp = scene.sprites["pokemon#{i}"]
      next if !sp || !sp.respond_to?(:z)
      v = AnimationPlayer::Helper.get_z_focus({ :focus => :user }, i, i)
      next if !v.is_a?(Numeric)
      if best_v22.nil? || v > best_v22
        best_v22 = v
        best_z = sp.z
      end
    end
    return [best_v22, best_z]
  end

  # Limita la profundidad de las partículas, como la del battler (la interfaz va por encima).
  # Spanish: z de cada particula con la formula de v22 (get_z_focus + Priority). La diferencia
  # respecto al battler dueño se traduce a pasos de BES (100 unidades de v22 = 1 paso).
  def self.place_particles(player, scene, user)
    return if !player
    lists = [player.instance_variable_get(:@particle_sprites) || []]
    (player.instance_variable_get(:@emitters) || []).each do |em|
      lists.push(em.instance_variable_get(:@particle_sprites) || [])
    end
    uidx = user ? user.index : nil
    lists.each do |list|
      list.each do |ps|
        owner_idx = (ps.owner_index && ps.owner_index >= 0) ? ps.owner_index : uidx
        owner = owner_idx ? scene.sprites["pokemon#{owner_idx}"] : nil
        screen = [:foreground, :midground, :background].include?(ps.focus_kind)
        next if !screen && (!owner || !owner.respond_to?(:z))
        v22_owner = nil
        if !screen
          owner_focus = (owner_idx == uidx) ? :user : :target
          v22_owner = AnimationPlayer::Helper.get_z_focus({ :focus => owner_focus }, uidx, owner_idx)
        end
        # Same terms as v22 'when :z': Z keyframe + movement offset + property offset + emitter offset.
        priority = 0
        vals = ps.respond_to?(:values) ? ps.values : nil
        priority += vals[:z] if vals && vals[:z].is_a?(Numeric)
        priority += vals[:auto_movement_z] if vals && vals[:auto_movement_z].is_a?(Numeric)
        offs = ps.respond_to?(:property_offsets) ? ps.property_offsets : nil
        priority += offs[:z] if offs && offs[:z].is_a?(Numeric)
        emp = ps.respond_to?(:emitter_params) ? ps.emitter_params : nil
        priority += emp[:z] if emp && emp[:z].is_a?(Numeric)
        priority = -priority if ps.foe_invert_z
        v22_z = v22_z_for(ps, uidx, owner_idx, priority)
        if screen
          ref_v22, ref_z = battler_ref(scene)
          next if !ref_v22
          base_z = ref_z + z_steps(v22_z - ref_v22)
        else
          base_z = owner.z + z_steps(v22_z - v22_owner)
        end
        ([ps.sprite].flatten + (ps.tiled_sprites || [])).each do |s|
          s.z = base_z if s && s.respond_to?(:z=)
        end
      end
    end
  end

  # Keeps a battler at the z it had before the animation.
  def self.hold_z(sprite, state)
    return if !sprite || !state || !state[:z] || !sprite.respond_to?(:z=)
    sprite.z = state[:z]
  end

  # Reproduce la animación v22 del movimiento. Devuelve true si se reprodujo.
  def self.play(scene, moveid, user, target, hitnum = 0)
    anim = find(moveid, hitnum, user ? user.index : 0)
    return false if !anim
    return play_anim(scene, anim, user, target)
  end

  # Valores por defecto de animaciones comunes (copiados de v22).
  COMMON_DEFAULTS = {
    "Snowstorm"         => "Hail",
    "HarshSun"          => "Sun",
    "HeavyRain"         => "Rain",
    "CriticalHitRateUp" => "StatUp",
    "Toxic"             => "Poison",
    "SuperShiny"        => "Shiny",
    "Clamp"             => "Bind",
    "FireSpin"          => "Bind",
    "Infestation"       => "Bind",
    "MagmaStorm"        => "FireSpin",
    "SandTomb"          => "Bind",
    "Wrap"              => "Bind",
    "EatBerry"          => "HeldItem"
  }

  # Animación común por nombre (StatUp, HealthUp, Shiny...), con la cadena de respaldos de v22.
  def self.find_common(name, user_index)
    return nil if !name
    current = name.to_s
    visited = [current]
    loop do
      found = find_common_exact(current)
      return found if found
      nxt = COMMON_DEFAULTS[current]
      break if !nxt || visited.include?(nxt)
      visited.push(nxt)
      current = nxt
    end
    return nil
  end

  def self.find_common_exact(name)
    GameData::Animation.each do |anim|
      next if !anim.common_animation? || anim.ignore
      next if anim.move != name
      return anim
    end
    return nil
  end

  # Reproduce una animación ya encontrada. Devuelve true si se reprodujo.
  def self.play_anim(scene, anim, user, target)
    return false if !AnimV22Config::ENABLED
    return false if !defined?(AnimationPlayer) || !defined?(GameData::Animation)

    targets = target ? [target] : nil
    saved = {}
    pos_before = {}
    [user, target].each do |b|
      next if !b
      sprite = scene.sprites["pokemon#{b.index}"]
      saved[b.index] = AnimV22Battle.snapshot(sprite)
      pos_before[b.index] = [sprite.x, sprite.y, sprite.ox, sprite.oy] if sprite
      AnimV22Battle.set_base_color(sprite)
      AnimV22Battle.anchor_to_feet(sprite)
      AnimV22Battle.set_focus_sprite(b.index, sprite)
    end
    databoxes = anim.hides_data_boxes
    hidden = []
    AnimV22Config::HIDE_WINDOWS.each do |name|
      w = scene.sprites[name]
      next if !w || !w.visible
      hidden.push(w)
      w.visible = false
    end
    scene.pbToggleDataboxes if databoxes
    ok = true
    begin
      player = AnimationPlayer.new(anim, user, targets, scene)
      AnimV22Mask.reset
      player.set_up
      player.start
      player.update
      AnimV22Battle.place_particles(player, scene, user)
      saved.keys.each { |i| AnimV22Battle.hold_z(scene.sprites["pokemon#{i}"], saved[i]) }
      AnimV22Mask.update(scene.viewport)
      loop do
        scene.pbGraphicsUpdate
        player.update
        AnimV22Battle.place_particles(player, scene, user)
        saved.keys.each { |i| AnimV22Battle.hold_z(scene.sprites["pokemon#{i}"], saved[i]) }
        AnimV22Mask.update(scene.viewport)
        break if player.can_continue_battle?
      end
      player.dispose
      AnimV22Mask.reset
    rescue => e
      AnimV22Mask.reset
      ok = false
      log_battle(anim.move, "ERROR #{e.class}: #{e.message}", e.backtrace)
    end
    log_battle(anim.move, "v22 OK (#{anim.move} v#{anim.version} #{anim.type})", nil) if ok
    # Diagnostico: color del battler del usuario antes y despues de restaurar.
    if anim && (sp = scene.sprites["pokemon#{user.index}"] rescue nil) && sp.respond_to?(:color)
      c = sp.color
      #log_battle(anim.move, "color antes de restaurar #{c.red},#{c.green},#{c.blue},#{c.alpha}", nil) if c
    end
    # Restaurar el estado de cada battler (posición, z, zoom, color...), también tras un error
    saved.each_pair do |index, state|
      s = scene.sprites["pokemon#{index}"]
      before = AnimV22Battle.color_text(s ? s.color : nil)
      AnimV22Battle.restore(s, state)
      after = AnimV22Battle.color_text(s ? s.color : nil)
      #AnimV22Battle.log_battle(anim.move, "color battler #{index}: antes #{before}, guardado #{AnimV22Battle.color_text(state[:color])}, despues #{after}", nil)
    end
    # Diagnostico: avisa si el battler no ha vuelto exactamente a su posicion inicial.
    pos_before.each_pair do |index, pb|
      sp = scene.sprites["pokemon#{index}"]
      next if !sp
      pa = [sp.x, sp.y, sp.ox, sp.oy]
      if pa != pb
        #AnimV22Battle.log_battle(anim.move, "DESPLAZAMIENTO battler #{index}: antes #{pb.inspect} despues #{pa.inspect}", nil)
      end
    end
    AnimV22Battle.clear_base_colors
    AnimV22Battle.clear_focus_sprites
    if user && (sp = scene.sprites["pokemon#{user.index}"] rescue nil) && sp.respond_to?(:color) && sp.color
      c = sp.color
      #log_battle(anim.move, "color tras restaurar #{c.red},#{c.green},#{c.blue},#{c.alpha}", nil)
    end
    hidden.each { |w| w.visible = true }
    scene.pbToggleDataboxes(true) if databoxes
    return ok
  end
end

class PokeBattle_Scene
  # Accesor que usa el reproductor de v22 (BES no lo tenía).
  def battle
    return @battle
  end

  alias pbAnimation_frames_legacy pbAnimation
  alias pbCommonAnimation_frames_legacy pbCommonAnimation

  # Animación común (StatUp, HealthUp, Shiny...): v22 si existe, si no la de BES.
  def pbCommonAnimation(animname, user, target, hitnum = 0)
    anim = AnimV22Battle.find_common(animname, user ? user.index : 0)
    if !(anim && AnimV22Battle.play_anim(self, anim, user, target))
      pbCommonAnimation_frames_legacy(animname, user, target, hitnum)
    end
  end

  # Animación v22 si existe; si no, la de fotogramas original de BES.
  def pbAnimation(moveid, user, target, hitnum = 0)
    if !AnimV22Battle.play(self, moveid, user, target, hitnum)
      pbAnimation_frames_legacy(moveid, user, target, hitnum)
    elsif PBMoveData.new(moveid).function == 0x69 && user && target
      # Transformación: igual que la rama original de BES
      pbChangePokemon(user, target.pokemon)
    end
  end
end

class PokeBattle_Battle
  # Tamaño de bando que usa el reproductor de v22 (1 en individual, 2 en doble).
  if !method_defined?(:pbSideSize)
    def pbSideSize(side)
      return (respond_to?(:doublebattle) && doublebattle) ? 2 : 1
    end
  end
end

# Emulation of v22 mask properties (MaskGraphic, MaskX/Y, MaskOpacity, MaskZoom)
# for mkxp-z builds that lack the pattern_* properties.
# Spanish: :clip compone solo los pixeles opacos del battler (preciso, mas lento);
# :rect dibuja la mascara en mosaico con blt (rapido, sin recorte a la silueta).
module AnimV22Mask
  ENABLED = true
  # :clip = recorte a la silueta con blt (rapido); :rect = mosaico sin recorte.
  MODE = :clip

  KEYS = {
    :pattern_scroll_x   => :scroll_x,
    :pattern_scroll_y   => :scroll_y,
    :pattern_zoom_x     => :zoom_x,
    :pattern_zoom_y     => :zoom_y,
    :pattern_opacity    => :opacity,
    :pattern_blend_type => :blend
  }

  @entries = {}
  @overlays = {}
  @sizes = {}
  @tiles = {}

  def self.entry_for(sprite)
    id = sprite.object_id
    @entries[id] ||= { :sprite => sprite, :graphic => nil, :props => {} }
    return @entries[id]
  end

  def self.set(sprite, name, value)
    return if sprite.nil?
    setter = name.to_s + "="
    if sprite.respond_to?(setter)
      sprite.send(setter, value)
      return
    end
    key = KEYS[name.to_sym]
    return if !key
    entry_for(sprite)[:props][key] = value
  end

  def self.set_graphic(sprite, name)
    return if !ENABLED
    return if sprite.nil? || name.nil? || name == ""
    entry_for(sprite)[:graphic] = name
  end

  def self.mask_size(name)
    return @sizes[name] if @sizes[name]
    src = RPG::Cache.load_bitmap("Graphics/Battle animations/", name)
    @sizes[name] = [src.width, src.height]
    return @sizes[name]
  end

  # Mosaico de la mascara con un periodo extra, para que el desplazamiento no deje huecos.
  def self.tile_for(name, bw, bh)
    key = [name, bw, bh]
    return @tiles[key] if @tiles[key]
    src = RPG::Cache.load_bitmap("Graphics/Battle animations/", name)
    w = src.width
    h = src.height
    k = (bw.to_f / w).ceil + 1
    m = (bh.to_f / h).ceil + 1
    tile = Bitmap.new(k * w, m * h)
    (0...m).each do |row|
      (0...k).each do |col|
        tile.blt(col * w, row * h, src, Rect.new(0, 0, w, h))
      end
    end
    @tiles[key] = tile
    return tile
  end

  # Negro opaco donde el battler es transparente. Con mezcla aditiva no suma nada,
  # asi que recorta la mascara a la silueta sin recomponer pixel a pixel.
  def self.eraser_for(entry, bmp)
    return entry[:eraser] if entry[:eraser] && entry[:bmp_id] == bmp.object_id
    eraser = Bitmap.new(bmp.width, bmp.height)
    black = Color.new(0, 0, 0, 255)
    (0...bmp.height).each do |y|
      (0...bmp.width).each do |x|
        eraser.set_pixel(x, y, black) if bmp.get_pixel(x, y).alpha == 0
      end
    end
    entry[:eraser] = eraser
    entry[:bmp_id] = bmp.object_id
    return eraser
  end

  def self.create_overlay(viewport, bmp, name)
    if MODE == :rect
      bitmap = tile_for(name, bmp.width, bmp.height)
    else
      bitmap = Bitmap.new(bmp.width, bmp.height)
    end
    sprite = RPG::Sprite.new(viewport)
    sprite.bitmap = bitmap
    sprite.blend_type = 1
    return { :overlay => sprite, :bitmap => bitmap }
  end

  def self.update(viewport)
    @entries.each_pair do |id, entry|
      sprite = entry[:sprite]
      next if !entry[:graphic]
      bmp = sprite.bitmap
      next if !bmp || bmp.width <= 0 || bmp.height <= 0
      begin
        mw, mh = mask_size(entry[:graphic])
      rescue
        next
      end
      next if mw <= 0 || mh <= 0
      ov = @overlays[id] ||= create_overlay(viewport, bmp, entry[:graphic])
      props = entry[:props]
      off_x = (-(props[:scroll_x] || 0).to_i) % mw
      off_y = (-(props[:scroll_y] || 0).to_i) % mh
      if MODE == :rect
        ov[:overlay].src_rect = Rect.new(off_x, off_y, bmp.width, bmp.height)
      else
        ov[:bitmap].clear
        ov[:bitmap].blt(0, 0, tile_for(entry[:graphic], bmp.width, bmp.height),
                        Rect.new(off_x, off_y, bmp.width, bmp.height))
        ov[:bitmap].blt(0, 0, eraser_for(entry, bmp), Rect.new(0, 0, bmp.width, bmp.height))
      end
      o = ov[:overlay]
      o.x = sprite.x
      o.y = sprite.y
      o.ox = sprite.ox
      o.oy = sprite.oy
      o.zoom_x = sprite.zoom_x
      o.zoom_y = sprite.zoom_y
      o.opacity = (props[:opacity] || 255)
      o.visible = sprite.visible
      o.z = sprite.z + 1
    end
  end

  def self.reset
    @overlays.each_pair do |id, ov|
      begin
        ov[:overlay].dispose if ov[:overlay] && !ov[:overlay].disposed?
        ov[:bitmap].dispose if MODE != :rect && ov[:bitmap] && !ov[:bitmap].disposed?
      rescue
      end
    end
    @entries.each_pair do |id, entry|
      begin
        entry[:eraser].dispose if entry[:eraser] && !entry[:eraser].disposed?
      rescue
      end
    end
    @tiles.each_pair do |key, tile|
      begin
        tile.dispose if tile && !tile.disposed?
      rescue
      end
    end
    @overlays = {}
    @entries = {}
    @tiles = {}
  end
end