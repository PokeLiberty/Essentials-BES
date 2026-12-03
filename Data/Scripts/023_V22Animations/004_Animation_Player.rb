#===============================================================================
# Battle animation player (v22 007/008/009), BES adapters and update scripts.
#===============================================================================
# invert (invertir colores de sprite): en mkxp-z BES puede no exponer el setter
# en todas las clases de sprite. Si falta, se guarda el valor (sin efecto visual).
[Sprite, RPG::Sprite].each do |klass|
  next if klass.method_defined?(:invert=)
  klass.class_eval do
    def invert=(value)
      @invert_value = value
    end
    def invert
      @invert_value
    end
  end
end

# Asigna una propiedad solo si el sprite la soporta, y registra una vez las que no.
# Las propiedades pattern_* (efectos de máscara) y otras que el mkxp-z de BES no tiene
# se ignoran sin interrumpir la animación.
module AnimV22Compat
  @seen = {}

  # Tiempo en segundos según los frames del juego (no depende de la velocidad real).
  # Graphics.frame_count avanza con cada Graphics.update; frame_rate son frames por segundo.
  # frames del juego a 40 fps base. Si el acelerado genera mas frames por segundo,
  # la animacion avanza mas deprisa (no depende de Graphics.frame_rate).
  BASE_FPS = 40.0

  def self.now
    if defined?(Graphics) && Graphics.respond_to?(:frame_count)
      return Graphics.frame_count.to_f / BASE_FPS
    end
    return Time.now.to_f
  end

  # Registra una vez por propiedad que el build no soporta (no detiene la animación).
  def self.unsupported(name, error)
    key = name.to_s
    return if @seen[key]
    @seen[key] = true
    begin
      File.open("Data/animations_battle_error.txt", "ab") do |f|
        f.write("#{Time.now} propiedad no soportada: #{key} (#{error.message})\r\n")
      end
    rescue
    end
  end

  def self.set(obj, name, value)
    return if obj.nil?
    setter = name.to_s + "="
    obj.send(setter, value) if obj.respond_to?(setter)
  end
end

module AnimV22Battle

  # Suma el color de la animacion (ponderado por su alfa) sobre el base, como un destello.
  # El alfa resultante es el mayor de los dos, para que el tinte base no desaparezca.
  def self.blend_over(base, anim)
    # Sin tinte base (alfa 0) se usa el color de la animacion tal cual; si no,
    # la mezcla diluiria colores de alfa bajo (p. ej. Aqua Ring) hasta hacerlos invisibles.
    return Color.new(anim.red, anim.green, anim.blue, anim.alpha) if base.alpha <= 0
    a = anim.alpha / 255.0
    r = [[base.red + anim.red * a, 255].min, 0].max
    g = [[base.green + anim.green * a, 255].min, 0].max
    b = [[base.blue + anim.blue * a, 255].min, 0].max
    return Color.new(r.round, g.round, b.round, [base.alpha, anim.alpha].max)
  end

  # Color base (Terastal/Dinamax) de cada battler durante una animacion.
  @base_colors = {}

  def self.set_base_color(sprite)
    return if !sprite || !sprite.respond_to?(:color)
    @base_colors[sprite.object_id] = copy_value(sprite.color)
  end

  def self.base_color_for(sprite)
    return nil if !sprite
    return @base_colors[sprite.object_id]
  end

  def self.clear_base_colors
    @base_colors = {}
  end

  # Sprite real de cada battler, usado como foco de la animacion.
  def self.set_focus_sprite(index, sprite)
    @focus_sprites ||= {}
    @focus_sprites[index] = sprite
  end

  def self.clear_focus_sprites
    @focus_sprites = {}
  end

  # Superpone el color de la animacion (con su alfa) sobre el base; el alfa base se mantiene.
  # Propiedades de un sprite de battler que el reproductor puede cambiar.
  STATE_PROPS = [:x, :y, :z, :ox, :oy, :zoom_x, :zoom_y, :angle, :opacity,
                 :tone, :color, :mirror, :blend_type, :visible, :src_rect]

  # Copia del valor. El sprite devuelve el MISMO objeto Color/Tone/Rect que luego
  # se modifica in situ (.set, src_rect.x=...). Guardar la referencia no guarda nada:
  # al restaurar, el valor "guardado" ya tiene la animacion aplicada.
  def self.copy_value(value)
    case value
    when Color then return Color.new(value.red, value.green, value.blue, value.alpha)
    when Tone  then return Tone.new(value.red, value.green, value.blue, value.gray)
    when Rect  then return Rect.new(value.x, value.y, value.width, value.height)
    end
    return value
  end

  def self.snapshot(sprite)
    state = {}
    return state if !sprite
    STATE_PROPS.each do |prop|
      state[prop] = copy_value(sprite.send(prop)) if sprite.respond_to?(prop)
    end
    return state
  end

  def self.restore(sprite, state)
    return if !sprite
    state.each_pair do |prop, value|
      next if value.nil?
      setter = prop.to_s + "="
      sprite.send(setter, value) if sprite.respond_to?(setter)
    end
  end

  # Texto del color de un sprite, para el registro de diagnostico.
  def self.color_text(color)
    return "nil" if color.nil?
    return "#{color.red},#{color.green},#{color.blue},#{color.alpha}"
  end

  SCREEN_W = defined?(DEFAULTSCREENWIDTH) ? DEFAULTSCREENWIDTH : 320
  SCREEN_H = defined?(DEFAULTSCREENHEIGHT) ? DEFAULTSCREENHEIGHT : 240
  # Posiciones de battlers: las mismas que usa la animación de fotogramas de BES
  # (PokeBattle_SceneConstants::FOCUSUSER/FOCUSTARGET), para que coincidan con
  # los sprites. Si no existen, se usan valores de v22 como respaldo.
  if defined?(PokeBattle_SceneConstants::FOCUSUSER_X)
    PLAYER_BASE_X = PokeBattle_SceneConstants::FOCUSUSER_X
    PLAYER_BASE_Y = PokeBattle_SceneConstants::FOCUSUSER_Y
    FOE_BASE_X    = PokeBattle_SceneConstants::FOCUSTARGET_X
    FOE_BASE_Y    = PokeBattle_SceneConstants::FOCUSTARGET_Y
  else
    PLAYER_BASE_X = 128
    PLAYER_BASE_Y = SCREEN_H - 80
    FOE_BASE_X    = SCREEN_W - 128
    FOE_BASE_Y    = (SCREEN_H * 3 / 4) - 112
  end

  # Copia de v22 (Battle::Visuals.pbBattlerPosition), con las constantes de arriba.
  def self.pbBattlerPosition(index, sideSize = 1)
    # si hay sprite real del battler, centrar la animacion en el (como hace BES).
    sp = (@focus_sprites || {})[index]
    if sp && sp.bitmap
      return [sp.x + sp.bitmap.width / 2, sp.y + sp.bitmap.height / 2]
    end
    # Start at the centre of the base for the appropriate side
    if (index & 1) == 0
      ret = [PLAYER_BASE_X, PLAYER_BASE_Y]
    else
      ret = [FOE_BASE_X, FOE_BASE_Y]
    end
    # Shift depending on index (no shifting needed for sideSize of 1)
    case sideSize
    when 2
      ret[0] += [-48, 48, 32, -32][index]
      ret[1] += [  0,  0, 16, -16][index]
    when 3
      ret[0] += [-80, 80,  0,  0, 80, -80][index]
      ret[1] += [  0,  0,  8, -8, 16, -16][index]
    end
    return ret
  end

  def self.front_filename(pkmn)
    return pbPokemonBitmapFile(pkmn.species, pkmn.shiny?, false)
  end

  def self.back_filename(pkmn)
    return pbPokemonBitmapFile(pkmn.species, pkmn.shiny?, true)
  end

  # Grito del Pokémon: BES lo resuelve con pbCryFile (ruta relativa a Audio/SE).
  def self.cry_filename(pokemon)
    return pbCryFile(pokemon)
  end

  def self.substitute_filename(back = false)
    return back ? "Graphics/Battlers/substitute_back" : "Graphics/Battlers/substitute"
  end

  # Tamaño de cada bando. BES no tiene pbSideSize; usa doublebattle.
  # Las batallas triples no están contempladas todavía.
  def self.side_size(scene, side)
    battle = scene.battle
    return 1 if !battle
    return (battle.doublebattle ? 2 : 1)
  end

  # Busca una animación nueva para un movimiento (BES usa números de movimiento).
  # Mismo criterio que try_get_better_move_animation de v22.
  def self.find_move_animation(moveid, user, hitnum = 0)
    return nil if !ENABLED || !user
    name = moveid.is_a?(Integer) ? getConstantName(PBMoves, moveid) : moveid.to_s
    return nil if !name
    anims = try_get(name, hitnum, user.index)
    anims = try_get(name, 0, user.index) if !anims && hitnum > 0
    return (anims && !anims.empty?) ? anims[rand(anims.length)] : nil
  end

  # Busca una animación común por nombre (p.ej. "HealthUp").
  def self.find_common_animation(animname)
    return nil if !ENABLED
    GameData::Animation.each do |anim|
      next if !anim.common_animation? || anim.ignore
      return anim if anim.move == animname.to_s
    end
    return nil
  end

  def self.try_get(name, version, user_index)
    ret = []
    backup = []
    GameData::Animation.each do |anim|
      next if !anim.move_animation? || anim.ignore
      next if anim.move != name
      next if anim.version != version
      if user_index.even?
        ret.push(anim) if !anim.opposing_animation?
      else
        (anim.opposing_animation?) ? ret.push(anim) : backup.push(anim)
      end
    end
    return ret if !ret.empty?
    return backup
  end

  # Reproduce una animación nueva en la escena. Restaura las posiciones de los battlers.
  def self.play(scene, anim, user, target)
    targets = target ? [target] : []
    saved = {}
    [user, target].each do |b|
      next if !b
      s = scene.sprites["pokemon#{b.index}"]
      saved[b.index] = [s.x, s.y] if s
    end
    player = AnimationPlayer.new(anim, user, targets, scene)
    player.set_up
    player.start
    player.update
    loop do
      scene.pbGraphicsUpdate
      scene.pbInputUpdate
      scene.pbFrameUpdate
      player.update
      break if player.can_continue_battle?
    end
    player.dispose
    saved.each_pair do |idx, xy|
      s = scene.sprites["pokemon#{idx}"]
      next if !s
      s.x = xy[0]
      s.y = xy[1]
    end
  end

end

module AnimV22Color
  def self.from_rgb(param)
    return Font.default_color if !param
    base_int = param.to_i(16)
    case param.length
    when 8   # 32-bit hex
      return Color.new(
        (base_int >> 24) & 0xFF,
        (base_int >> 16) & 0xFF,
        (base_int >> 8) & 0xFF,
        (base_int) & 0xFF
      )
    when 6   # 24-bit hex
      return Color.new(
        (base_int >> 16) & 0xFF,
        (base_int >> 8) & 0xFF,
        (base_int) & 0xFF
      )
    when 4   # 15-bit hex
      return Color.new(
        ((base_int) & 0x1F) << 3,
        ((base_int >> 5) & 0x1F) << 3,
        ((base_int >> 10) & 0x1F) << 3
      )
    when 1, 2   # Color number
      case base_int
      when 0 then return Color.white
      when 1 then return Color.blue
      when 2 then return Color.red
      when 3 then return Color.green
      when 4 then return Color.cyan
      when 5 then return Color.pink
      when 6 then return Color.yellow
      when 7 then return Color.gray
      else        return Font.default_color
      end
    end
    return Font.default_color
  end
end

module AnimV22Tone
  def self.from_rgbg(param)
    case param.length
    when 12   # 32-bit hex with +/- for each part
      return Tone.new(
        param[0, 3].to_i(16),
        param[3, 3].to_i(16),
        param[6, 3].to_i(16),
        param[9, 3].to_i(16)
      )
    end
    return Tone.new(0, 0, 0, 0)
  end
end

# Sustituto de HandlerHash de v22 (que usa add(clave) do ... end).
# El HandlerHash de BES recibe el manejador como argumento, no como bloque.
class AnimV22Hash
  def initialize
    @hash = {}
  end

  def [](key)
    return @hash[key]
  end

  def add(key, handler = nil, &block)
    @hash[key] = handler || block
  end

  def remove(key)
    @hash.delete(key)
  end

  def keys
    return @hash.keys
  end

  def trigger(key, *args)
    handler = @hash[key]
    return nil if !handler
    return handler.call(*args)
  end
end

#===============================================================================
#
#===============================================================================
class AnimationPlayer
  class FakeBattler
    attr_reader :index, :idxOwnSide
    attr_reader :pokemon

    def initialize(index, species, form = 0, gender = 0)
      @index = index
      @idxOwnSide = index & 1
      @pokemon = AnimationPlayer::FakePokemon.new(species, form, gender)
    end
  end

  class FakePokemon
    attr_reader :species, :form, :gender

    def initialize(species, form = 0, gender = 0)
      # NOTE: species will be a string, but it doesn't need to be a symbol.
      @species = species
      @form = form
      @gender = gender
    end

    def shiny?
      return false
    end
  end

  #-----------------------------------------------------------------------------

  attr_accessor :looping
  attr_reader   :slowdown   # 1 = normal speed, 2 = half speed, 3 = one third speed, etc.
  attr_reader   :sprites, :particle_sprites, :emitters
  attr_reader   :user, :targets
  attr_reader   :visuals
  attr_reader   :forceInvisibilities, :forceSubstitutes

  # animation is either a GameData::Animation or a hash made from one.
  # user is a Battler or FakeBattler, or nil if there is no user.
  # targets is an array of Battlers or FakeBattlers, or nil if there are none.
  # visuals is either PokeBattle_Scene or AnimationEditor::Canvas.
  def initialize(animation, user, targets, visuals)
    @animation = animation
    @user = user
    @targets = targets
    @visuals = visuals
    @side_sizes = [1, 1]
    if @visuals.is_a?(PokeBattle_Scene)
      @side_sizes[0] = @visuals.battle.pbSideSize(0)
      @side_sizes[1] = @visuals.battle.pbSideSize(1)
    elsif (defined?(AnimationEditor::Canvas) && @visuals.is_a?(AnimationEditor::Canvas))
      @side_sizes[0] = @visuals.side_size(0)
      @side_sizes[1] = @visuals.side_size(1)
    end
    @forceInvisibilities = []
    @forceSubstitutes = []
    @viewport = @visuals.viewport
    @sprites = @visuals.sprites
    initialize_battler_sprite_names
    initialize_battler_coordinates
    @looping = false
    @slowdown = 1
    @timer_start = nil
    @particle_sprites = []   # Each is a ParticleSprite
    @emitters = []
    @fps = (@animation.is_a?(GameData::Animation)) ? @animation.fps : @animation[:fps]
    @duration = total_duration
  end

  # Doesn't actually create any sprites; just gathers them into a more useful
  # array.
  def initialize_battler_sprite_names
    @battler_filenames = []
    if @user
      @battler_filenames[@user.index] = []
      if @forceSubstitutes[@user.index]
        @battler_filenames[@user.index].push(AnimV22Battle.substitute_filename)
        @battler_filenames[@user.index].push(AnimV22Battle.substitute_filename(true))
      else
        pkmn = @user.pokemon
        @battler_filenames[@user.index].push(AnimV22Battle.front_filename(pkmn)
        )
        @battler_filenames[@user.index].push(AnimV22Battle.back_filename(pkmn)
        )
      end
    end
    (@targets || []).each do |target|
      if @forceSubstitutes[target.index]
        @battler_filenames[target.index].push(AnimV22Battle.substitute_filename)
        @battler_filenames[target.index].push(AnimV22Battle.substitute_filename(true))
      else
        pkmn = target.pokemon
        @battler_filenames[target.index] = []
        @battler_filenames[target.index].push(AnimV22Battle.front_filename(pkmn)
        )
        @battler_filenames[target.index].push(AnimV22Battle.back_filename(pkmn)
        )
      end
    end
  end

  # Get the centers of each battler involved in the animation.
  def initialize_battler_coordinates
    @user_coords = nil
    if @user
      sprite = @sprites["pokemon#{@user.index}"]
      @user_coords = [sprite.x - sprite.ox + (sprite.bitmap.width / 2),
                      sprite.y - sprite.oy + (sprite.bitmap.height / 2)]
    end
    @target_coords = []
    (@targets || []).each do |target|
      sprite = @sprites["pokemon#{target.index}"]
      @target_coords[target.index] = [sprite.x - sprite.ox + (sprite.bitmap.width / 2),
                                      sprite.y - sprite.oy + (sprite.bitmap.height / 2)]
    end
  end

  def dispose
    @particle_sprites.each { |particle| (particle ? particle.dispose : nil) }
    @particle_sprites.clear
    @emitters.each { |emitter| (emitter ? emitter.dispose : nil) }
    @emitters.clear
  end

  #-----------------------------------------------------------------------------

  def particles
    return (@animation.is_a?(GameData::Animation)) ? @animation.particles : @animation[:particles]
  end

  # Return value is in seconds.
  def total_duration
    ret = AnimationPlayer::Helper.get_duration(particles) / @fps.to_f
    ret *= @slowdown
    return ret
  end

  def slowdown=(value)
    @slowdown = value
    @duration = total_duration
  end

  # If the particle's focus is :user_and_target, this will return the user's
  # index.
  def index_of_particle_focus(particle, target_idx = -1)
    ret = -1
    if GameData::Animation::FOCUS_TYPES_WITH_USER.include?(particle[:focus])
      ret = @user.index
    elsif GameData::Animation::FOCUS_TYPES_WITH_TARGET.include?(particle[:focus])
      ret = target_idx
    end
    return ret
  end

  #-----------------------------------------------------------------------------

  def start
    @timer_start = AnimV22Compat.now
  end

  def playing?
    return !@timer_start.nil?
  end

  def finish
    @timer_start = nil
    @finished = true
    ((@animation.is_a?(GameData::Animation)) ? @animation.scripts : @animation[:scripts]).each do |script|
      next if !AnimationPlayer::END_ANIMATION_SCRIPTS[script]
      AnimationPlayer::END_ANIMATION_SCRIPTS.trigger(script, self)
    end
  end

  def finished?
    return @finished
  end

  def can_continue_battle?
    return finished?
  end

  #-----------------------------------------------------------------------------

  # Creates sprites and ParticleSprites, and sets sprite properties that won't
  # change during the animation.
  def set_up
    particles.each do |particle|
      if (particle[:emitter_type] || :none) != :none
        set_up_emitter(particle)
        next
      end
      if GameData::Animation::FOCUS_TYPES_WITH_TARGET.include?(particle[:focus]) && @targets
        # One sprite per target
        one_per_side = [:target_side_foreground, :target_side_background].include?(particle[:focus])
        sides_covered = []
        @targets.each do |target|
          next if one_per_side && sides_covered.include?(target.index % 2)
          create_particle_sprite(particle, target.index)
          sides_covered.push(target.index % 2)
        end
      else
        # One sprite
        create_particle_sprite(particle)
      end
    end
    reset_particle_sprites
  end

  # Sets the initial properties of all sprites, and marks all processes as not
  # yet started.
  def reset_particle_sprites
    @particle_sprites.each { |particle| particle.reset_processes }
    @emitters.each { |emitter| emitter.reset_processes }
  end

  #-----------------------------------------------------------------------------

  def create_particle_sprite(particle, target_idx = -1)
    particle_sprite = AnimationPlayer::ParticleSprite.new(particle[:name])
    @particle_sprites.push(particle_sprite)
    create_particle_sprite_assign_sprite(particle_sprite, particle, target_idx)
    create_particle_sprite_set_coordinates(particle_sprite, particle, target_idx)
    create_particle_sprite_set_flips(particle_sprite, particle, target_idx)
    create_particle_sprite_set_base_property_offsets(particle_sprite, particle, target_idx)
    create_particle_sprite_add_commands(particle_sprite, particle, target_idx)
  end

  def create_particle_sprite_assign_sprite(particle_sprite, particle, target_idx = -1)
    # Get/create a sprite
    sprite = nil
    sprite2 = nil
    is_battler_sprite = false
    case particle[:name]
    when "User"
      sprite = @sprites["pokemon#{@user.index}"]
      is_battler_sprite = true
    when "Target"
      sprite = @sprites["pokemon#{target_idx}"]
      is_battler_sprite = true
    when "SE"
      # Intentionally no sprite created
    else
      sprite = Sprite.new(@viewport)
    end
    return if sprite.nil?
    # Apply sprite to particle sprite
    particle_sprite.set_sprite(sprite, is_battler_sprite)
    if particle[:second_layer]
      sprite2 = Sprite.new(@viewport)
      particle_sprite.set_sprite(sprite2, false)
    end
    # Set sprite's graphic and ox/oy
    if !is_battler_sprite
      AnimationPlayer::Helper.set_bitmap_and_origin(
        particle, sprite, (@user ? @user.index : nil), target_idx,
        @battler_filenames[(@user ? @user.index : nil) || -1], @battler_filenames[target_idx]
      )
      AnimationPlayer::Helper.set_bitmap_and_origin(
        particle, sprite2, (@user ? @user.index : nil), target_idx,
        @battler_filenames[(@user ? @user.index : nil) || -1], @battler_filenames[target_idx]
      )
      if particle[:graphic].to_s =~ /\A(USER|TARGET)/
        idx = ($1 == "USER") ? (@user ? @user.index : nil) : target_idx
        if idx && @sprites["pokemon#{idx}"]
          AnimationPlayer::Helper.copy_battler_look(sprite, @sprites["pokemon#{idx}"])
          particle_sprite.shares_bitmap = true
        end
      end
      if particle[:tiled_graphic]
        particle_sprite.set_tiled_sprites(particle, (@user ? @user.index : nil), target_idx,
                                          @battler_filenames[(@user ? @user.index : nil) || -1],
                                          @battler_filenames[target_idx])
      end
    end
    case particle[:graphic]
    when "USER", "USER_OPP", "USER_FRONT", "USER_BACK"
      particle_sprite.forceInvisibility = @forceInvisibilities[@user.index]
    when "TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"
      particle_sprite.forceInvisibility = @forceInvisibilities[target_idx]
    end
    if sprite && (particle[:mask_graphic] || "") != ""
      if sprite.respond_to?(:pattern=)
        sprite.pattern = RPG::Cache.load_bitmap("Graphics/Battle animations/", particle[:mask_graphic] || "")
      else
        AnimV22Mask.set_graphic(sprite, particle[:mask_graphic] || "")
      end
    end
  end

  # Calculate x/y/z focus values and additional x/y modifier and pass them all
  # to particle_sprite.
  def create_particle_sprite_set_coordinates(particle_sprite, particle, target_idx = -1)
    focus_xy = AnimationPlayer::Helper.get_xy_focus(
      particle, (@user ? @user.index : nil), target_idx, @user_coords, @target_coords[target_idx], @side_sizes
    )
    offset_xy = AnimationPlayer::Helper.get_xy_offset(particle, (particle_sprite.sprite) ? particle_sprite.sprite[0] : nil)
    case particle[:graphic]
    when "USER", "USER_OPP", "USER_FRONT", "USER_BACK"
      sprite = @sprites["pokemon#{@user.index}"]
      particle_sprite.sprite.each do |spr|
        spr.ox = sprite.ox
        spr.oy = sprite.oy
      end
      offset_xy[0] += sprite.ox - (sprite.bitmap.width / 2)
      offset_xy[1] += sprite.oy - sprite.bitmap.height
    when "TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"
      sprite = @sprites["pokemon#{target_idx}"]
      particle_sprite.sprite.each do |spr|
        spr.ox = sprite.ox
        spr.oy = sprite.oy
      end
      offset_xy[0] += sprite.ox - (sprite.bitmap.width / 2)
      offset_xy[1] += sprite.oy - sprite.bitmap.height
    end
    focus_z = AnimationPlayer::Helper.get_z_focus(particle, (@user ? @user.index : nil), target_idx)
    particle_sprite.focus_xy = focus_xy
    particle_sprite.offset_xy = offset_xy
    particle_sprite.focus_z = focus_z
  end

  # Set whether properties should be modified if the particle's target is on the
  # opposing side.
  def create_particle_sprite_set_flips(particle_sprite, particle, target_idx = -1)
    relative_to_index = index_of_particle_focus(particle, target_idx)
    no_user = (@animation.is_a?(GameData::Animation)) ? @animation.no_user : @animation[:no_user]
    if (relative_to_index >= 0 && relative_to_index.odd?) ||   # Focus is on opposing side
       (relative_to_index < 0 && !no_user && @user.index.odd?)   # Focus is screen and user exists on opposing side
      particle_sprite.foe_invert_z = particle[:foe_invert_z]
      return if GameData::Animation::FOCUS_TYPES_WITH_USER_AND_TARGET.include?(particle[:focus])
      particle_sprite.foe_invert_x = particle[:foe_invert_x]
      particle_sprite.foe_invert_y = particle[:foe_invert_y]
      particle_sprite.foe_flip     = particle[:foe_flip]
    end
  end

  def create_particle_sprite_set_base_property_offsets(particle_sprite, particle, target_idx = -1)
    particle_sprite.initial_angle = particle[:initial_angle] || :none
    relative_to_index = index_of_particle_focus(particle, target_idx)
    if relative_to_index >= 0
      case particle[:initial_angle] || :none
      when :particle_to_focus
        val = AnimationPlayer::Helper.initial_angle_between(
          particle, particle_sprite.focus_xy, particle_sprite.offset_xy
        )
        particle_sprite.set_base_property_offset(:angle, val)
      end
    end
    if particle[:random_angle_range] && particle[:random_angle_range] != GameData::Animation::PARTICLE_KEYFRAME_DEFAULT_VALUES[:random_angle_range]
      ang = rand(-particle[:random_angle_range], particle[:random_angle_range])
      particle_sprite.set_base_property_offset(:angle, ang)
    end
    particle_sprite.random_invert_angle = particle[:random_invert_angle]
    particle_sprite.random_invert_flip = particle[:random_invert_flip]
  end

  def create_particle_sprite_add_commands(particle_sprite, particle, target_idx = -1)
    # Find earliest command and add a "make visible" command then
    if particle_sprite.sprite && !particle_sprite.is_battler_sprite?
      first_cmd = AnimationPlayer::Helper.get_first_command_frame(particle)
      particle_sprite.add_set_process(:visible, first_cmd * @slowdown / @fps.to_f, true) if first_cmd >= 0
      # Apply random frame
      if particle[:random_frame_max] && particle[:random_frame_max] > 0
        particle_sprite.add_set_process(:frame, first_cmd * @slowdown / @fps.to_f, rand(particle[:random_frame_max] + 1))
      end
    end
    # Add all commands
    particle.each_pair do |property, cmds|
      next if !cmds.is_a?(Array) || cmds.empty?
      next if [:x, :y].include?(property) && particle[:polar_coordinates]
      next if [:r, :theta].include?(property) && !particle[:polar_coordinates]
      cmds.each do |cmd|
        if cmd[1] > 0
          particle_sprite.add_move_process(property, cmd[0] * @slowdown / @fps.to_f, cmd[1] * @slowdown / @fps.to_f, cmd[2], cmd[3] || :linear)
          next
        elsif particle_sprite.sprite
          particle_sprite.add_set_process(property, cmd[0] * @slowdown / @fps.to_f, cmd[2])
          next
        end
        # SE particle
        filename = nil
        case property
        when :user_cry
          filename = AnimV22Battle.cry_filename(@user.pokemon) if @user
        when :target_cry
          # NOTE: If there are multiple targets, only the first one's cry
          #       will be played.
          if @targets && !@targets.empty?
            filename = AnimV22Battle.cry_filename(@targets.first.pokemon)
          end
        else
          filename = "Anim/" + cmd[2]
        end
        particle_sprite.add_set_process(property, cmd[0] * @slowdown / @fps.to_f, [filename, cmd[3], cmd[4]]) if filename
      end
    end
  end

  #-----------------------------------------------------------------------------

  def set_up_emitter(particle)
    emitter = AnimationPlayer::Emitter.new(@viewport, particle, @fps)
    @emitters.push(emitter)
    emitter.slowdown = @slowdown
    emitter.set_user_and_targets(@user, @targets)
    emitter.set_sprites(@sprites)
    emitter.set_battler_filenames(@battler_filenames)
    emitter.forceInvisibilities = @forceInvisibilities
    emitter.set_focus_coords(@user_coords, @target_coords)
    emitter.set_side_sizes(@side_sizes)
    emitter.no_user = (@animation.is_a?(GameData::Animation)) ? @animation.no_user : @animation[:no_user]
    emitter.no_target = (@animation.is_a?(GameData::Animation)) ? @animation.no_target : @animation[:no_target]
    set_up_emitter_parameters(emitter, particle)
    add_emitter_commands(emitter, particle)
  end

  def set_up_emitter_parameters(emitter, particle)
    emitter.emitter_position_polar_coordinates = particle[:emitter_position_polar_coordinates]
    emitter.emitter_spawn_polar_coordinates = particle[:emitter_spawn_polar_coordinates]
  end

  def add_emitter_commands(emitter, particle)
    # Particle commands are given to the emitter as though they begin at
    # keyframe 0]
    frame_offset = AnimationPlayer::Helper.get_first_command_frame(
      particle, AnimationPlayer::Emitter::PARTICLE_PROPERTIES
    )
    # Add all commands
    particle.each_pair do |property, cmds|
      next if !cmds.is_a?(Array) || cmds.empty?
      next if [:x, :y].include?(property) && particle[:polar_coordinates]
      next if [:r, :theta].include?(property) && !particle[:polar_coordinates]
      cmds.each do |cmd|
        if AnimationPlayer::Emitter::PARTICLE_PROPERTIES.include?(property)
          if cmd[1] > 0
            emitter.add_move_process(property, (cmd[0] - frame_offset) * @slowdown / @fps.to_f, cmd[1] * @slowdown / @fps.to_f, cmd[2], cmd[3] || :linear)
          else
            emitter.add_set_process(property, (cmd[0] - frame_offset) * @slowdown / @fps.to_f, cmd[2])
          end
        else
          if cmd[1] > 0
            emitter.add_emitter_move_process(property, cmd[0] * @slowdown / @fps.to_f, cmd[1] * @slowdown / @fps.to_f, cmd[2], cmd[3] || :linear)
          else
            emitter.add_emitter_set_process(property, cmd[0] * @slowdown / @fps.to_f, cmd[2])
          end
        end
      end
    end
  end

  #-----------------------------------------------------------------------------

  def update
    return if !playing?
    if @need_reset
      reset_particle_sprites
      start
      @need_reset = false
    end
    time_now = AnimV22Compat.now
    elapsed_time = time_now - @timer_start
    # Update all particles/sprites
    @particle_sprites.each { |particle| particle.update(elapsed_time) }
    @emitters.each { |emitter| emitter.update(elapsed_time) }
    # Run update scripts
    ((@animation.is_a?(GameData::Animation)) ? @animation.scripts : @animation[:scripts]).each do |script|
      next if !AnimationPlayer::UPDATE_ANIMATION_SCRIPTS[script]
      AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.trigger(script, self, elapsed_time / @slowdown)
    end
    # Finish or loop the animation
    if elapsed_time >= @duration
      if looping
        @need_reset = true
      else
        finish
      end
    end
  end
end

#===============================================================================
# NOTE: This assumes that processes are added (for a given property) in the
#       order they happen.
#===============================================================================
class AnimationPlayer::ParticleSprite
  attr_reader   :name
  attr_reader   :sprite, :tiled_sprites
  attr_accessor :focus_xy, :offset_xy, :focus_z
  attr_reader   :property_offsets
  attr_accessor :initial_angle, :random_invert_angle, :random_invert_flip
  attr_accessor :foe_invert_x, :foe_invert_y, :foe_invert_z, :foe_flip
  attr_accessor :slowdown
  attr_reader   :values
  attr_accessor :forceInvisibility
  # true si el bitmap pertenece al battler (copias residuales): no se libera.
  attr_accessor :shares_bitmap
  # Used by particles from emitter
  attr_reader   :emitter_params

  def initialize(name)
    @name = name
    @property_offsets = {}
    @processes = []
    @sprite = nil
    @is_battler_sprite = false
    @emitter_params = {:type => :none, :start_time => 0}
    @slowdown = 1
    initialize_values
  end

  def initialize_values
    @values = GameData::Animation::PARTICLE_KEYFRAME_DEFAULT_VALUES.clone
  end

  def dispose
    return if is_battler_sprite? || !@sprite || @sprite.empty?
    @sprite.each do |spr|
      (spr.bitmap && !@shares_bitmap) ? spr.bitmap.dispose : nil
      spr.dispose
    end
    @sprite.clear
    if @tiled_sprites
      @tiled_sprites.each { |spr| (spr ? spr.dispose : nil) }
      @tiled_sprites.clear
    end
  end

  #-----------------------------------------------------------------------------

  # NOTE: is_battler is needed because sprite.is_a?(PokemonBattlerSprite)
  #       won't work in the Animation Editor, where battler sprites are just
  #       Sprites.
  def set_sprite(sprite, is_battler = false)
    @sprite ||= []
    @sprite.push(sprite)
    set_as_battler_sprite if is_battler
  end

  def set_tiled_sprites(particle, user_index, target_index, user_sprites, target_sprites)
    @tiled_sprites = []
    3.times do |i|
      @tiled_sprites.push(Sprite.new(@sprite[0].viewport))
      AnimationPlayer::Helper.set_bitmap_and_origin(
        particle, @tiled_sprites.last, user_index, target_index, user_sprites, target_sprites
      )
    end
  end

  def set_as_battler_sprite
    @is_battler_sprite = true
    @values[:visible] = true
  end

  def is_battler_sprite?
    return @is_battler_sprite
  end

  #-----------------------------------------------------------------------------

  def set_base_property_offset(property, value)
    @property_offsets[property] = value
  end

  #-----------------------------------------------------------------------------

  # start_time is in seconds.
  def add_set_process(property, start_time, value)
    add_move_process(property, start_time, 0, value, :none)
  end

  # start_time and duration are in seconds.
  def add_move_process(property, start_time, duration, value, interpolation = :linear)
    # First nil is progress (nil = not started, true = running, false = finished)
    # Second nil is start value (set when the process starts running)
    @processes.push([property, start_time, duration, value, interpolation, nil, nil])
  end

  def delete_processes(property)
    @processes.delete_if { |process| process[0] == property }
  end

  # Sets sprite's initial properties. For looping purposes.
  def reset_processes
    initialize_values
    set_as_battler_sprite if is_battler_sprite?   # Start battler sprites as visible
    @values.each_pair { |property, value| apply_sprite_property(property, value) }
    @processes.each { |process| process[5] = nil }
  end

  #-----------------------------------------------------------------------------

  def start_process(process)
    return if !process[5].nil?
    process[6] = @values[process[0]]
    process[5] = true
  end

  def update_process_value(process, elapsed_time)
    # SetXYZ
    if process[2] == 0
      @values[process[0]] = process[3]
      process[5] = false   # Mark process as finished
      return
    end
    # MoveXYZ
    case process[0]
    when :color, :color2
      new_val = []
      4.times do |i|   # R, G, B, A
        start_val = process[6][2 * i, 2].to_i(16)
        end_val = process[3][2 * i, 2].to_i(16)
        val = AnimationPlayer::Helper.interpolate(
          process[4], start_val, end_val, process[2],
          process[1], elapsed_time
        )
        new_val.push(sprintf("%02X", val))
      end
      @values[process[0]] = new_val.join
    when :tone, :tone2
      new_val = []
      4.times do |i|   # R, G, B, G
        start_val = process[6][3 * i, 3].to_i(16)
        end_val = process[3][3 * i, 3].to_i(16)
        val = AnimationPlayer::Helper.interpolate(
          process[4], start_val, end_val, process[2],
          process[1], elapsed_time
        )
        new_val.push(((val >= 0) ? "+" : "-") + sprintf("%02X", val.abs))
      end
      @values[process[0]] = new_val.join
    else
      @values[process[0]] = AnimationPlayer::Helper.interpolate(
        process[4], process[6], process[3], process[2],
        process[1], elapsed_time
      )
    end
    # Mark process as finished (if it has)
    process[5] = false if elapsed_time >= process[1] + process[2]
  end

  # Calculates (usually only) :x and :y based on the emitter type.
  def update_emitter_type_properties(elapsed_time, changed_properties)
    return if (@emitter_params[:type] || :none) == :none
    delta_t = (elapsed_time - @emitter_params[:start_time]) / @slowdown.to_f
    case @emitter_params[:type]
    when :no_movement
      # NOTE: This doesn't change any properties.
    when :straight
      if @emitter_params[:speed_x] != 0
        new_x = (@emitter_params[:speed_x] * delta_t).round
        @values[:auto_movement_x] = new_x
        changed_properties.push(:x)
      end
      if @emitter_params[:speed_y] != 0
        new_y = (@emitter_params[:speed_y] * delta_t).round
        @values[:auto_movement_y] = new_y
        changed_properties.push(:y)
      end
    when :projectile
      if @emitter_params[:speed_x] != 0
        new_x = (@emitter_params[:speed_x] * delta_t).round
        @values[:auto_movement_x] = new_x
        changed_properties.push(:x)
      end
      if @emitter_params[:speed_y] != 0 || @emitter_params[:gravity] != 0
        new_y = ((@emitter_params[:speed_y] * delta_t) + (@emitter_params[:gravity] * delta_t * delta_t / 2)).round   # s = ut + 1/2 at^2
        @values[:auto_movement_y] = new_y
        changed_properties.push(:y)
      end
    when :dampened
      use_time = delta_t
      if @emitter_params[:deceleration] > 0
        balance_time = (@emitter_params[:speed].to_f / @emitter_params[:deceleration]).abs
        use_time = balance_time if use_time > balance_time
      end
      if @emitter_params[:speed_x] != 0
        new_x = ((@emitter_params[:speed_x] * use_time) + (@emitter_params[:deceleration_x] * use_time * use_time / 2)).round   # s = ut + 1/2 at^2
        @values[:auto_movement_x] = new_x
        changed_properties.push(:x)
      end
      if @emitter_params[:speed_y] != 0
        new_y = ((@emitter_params[:speed_y] * use_time) + (@emitter_params[:deceleration_y] * use_time * use_time / 2)).round   # s = ut + 1/2 at^2
        @values[:auto_movement_y] = new_y
        changed_properties.push(:y)
      end
    when :helix
      if @emitter_params[:period_x] != 0
        new_angle = @emitter_params[:direction] || 0
        new_angle += (360 * delta_t / @emitter_params[:period_x]) * ((@emitter_params[:clockwise]) ? -1 : 1)
        new_x = @values[:radius_x] * @emitter_params[:radius_x_mult] * Math.sin(new_angle * Math::PI / 180)
        @values[:auto_movement_x] = new_x
        changed_properties.push(:x)
      end
      if @emitter_params[:speed] != 0
        new_y = (@emitter_params[:speed] * delta_t).round
        @values[:auto_movement_y] = new_y
        changed_properties.push(:y)
      end
      if @emitter_params[:period_z] != 0
        new_angle = @emitter_params[:direction] || 0
        new_angle += (360 * delta_t / @emitter_params[:period_z]) * ((@emitter_params[:clockwise]) ? -1 : 1)
        new_z = @values[:radius_z] * @emitter_params[:radius_z_mult] * Math.cos(new_angle * Math::PI / 180)
        @values[:auto_movement_z] = new_z
        changed_properties.push(:z)
      end
    when :polar
      if @emitter_params[:period_x] != 0
        new_angle = @emitter_params[:direction] || 0
        new_angle += (360 * delta_t / @emitter_params[:period_x]) * ((@emitter_params[:clockwise]) ? -1 : 1)
        new_x = @values[:radius_x] * @emitter_params[:radius_x_mult] * Math.cos(new_angle * Math::PI / 180)
        @values[:auto_movement_x] = new_x
        changed_properties.push(:x)
      end
      if @emitter_params[:period_y] != 0
        new_angle = (@emitter_params[:direction] || 0) + (360 * delta_t / @emitter_params[:period_y])
        new_y = -@values[:radius_y] * @emitter_params[:radius_y_mult] * Math.sin(new_angle * Math::PI / 180)
        @values[:auto_movement_y] = new_y
        changed_properties.push(:y)
      end
    end
  end

  def update_sprite(changed_properties)
    changed_properties.uniq!
    changed_properties.each do |property|
      apply_sprite_property(property, @values[property])
    end
  end

  def apply_sprite_property(property, value)
    begin
      if !@sprite
        pbSEPlay(*value) if [:se, :user_cry, :target_cry].include?(property) && value
        return
      end
      case property
      when :x, :spawn_x_offset, :spawn_x_multiplier
        value = @values[:x].round   # Spawn point to current location
        value += @values[:auto_movement_x] || 0   # Used by emitters
        spawn_offset = (@property_offsets[:spawn_x] || 0) + (@values[:spawn_x_offset] || 0)
        spawn_offset *= @values[:spawn_x_multiplier] / 100.0
        value += spawn_offset   # Emitter to spawn point
        value += @property_offsets[:emitter_x] || 0   # Focus to emitter
        value *= @emitter_params[:x_multiplier] || 1
        value *= -1 if @foe_invert_x
        AnimationPlayer::Helper.apply_xy_value_using_focus_to_sprite(@sprite[0], :x, value, @focus_xy)   # Screen to focus
        @sprite[0].x += @offset_xy[0]
        # Apply value to other sprites
        apply_sprite_property(:x2, @values[:x2])   # Second layer
        if @tiled_sprites
          while @sprite[0].x < 0
            @sprite[0].x += @sprite[0].src_rect.width
          end
          while @sprite[0].x >= @sprite[0].src_rect.width
            @sprite[0].x -= @sprite[0].src_rect.width
          end
          @tiled_sprites.each_with_index do |spr, i|
            spr.x = @sprite[0].x
            spr.x -= @sprite[0].src_rect.width if i.even?
          end
        end
        apply_sprite_property_override(:angle)
      when :x2
        @sprite[1].x = @sprite[0].x + value if @sprite[1]
      when :y, :spawn_y_offset, :spawn_y_multiplier
        value = @values[:y].round   # Spawn point to current location
        value += @values[:auto_movement_y] || 0   # Used by emitters
        spawn_offset = (@property_offsets[:spawn_y] || 0) + (@values[:spawn_y_offset] || 0)
        spawn_offset *= @values[:spawn_y_multiplier] / 100.0
        value += spawn_offset   # Emitter to spawn point
        value += @property_offsets[:emitter_y] || 0   # Focus to emitter
        value *= @emitter_params[:y_multiplier] || 1
        value *= -1 if @foe_invert_y
        AnimationPlayer::Helper.apply_xy_value_using_focus_to_sprite(@sprite[0], :y, value, @focus_xy)   # Screen to focus
        @sprite[0].y += @offset_xy[1]
        # Apply value to other sprites
        apply_sprite_property(:y2, @values[:y2])   # Second layer
        if @tiled_sprites
          while @sprite[0].y < 0
            @sprite[0].y += @sprite[0].src_rect.height
          end
          while @sprite[0].y >= @sprite[0].src_rect.height
            @sprite[0].y -= @sprite[0].src_rect.height
          end
          @tiled_sprites.each_with_index do |spr, i|
            spr.y = @sprite[0].y
            spr.y -= @sprite[0].src_rect.height if i > 0
          end
        end
        apply_sprite_property_override(:angle)
      when :y2
        @sprite[1].y = @sprite[0].y + value if @sprite[1]
      when :r, :theta
        dist = @values[:r]
        dir = @values[:theta]
        @values[:x] = (dist * Math.cos(dir * Math::PI / 180)).round
        @values[:y] = (-dist * Math.sin(dir * Math::PI / 180)).round
        apply_sprite_property(:x, @values[:x])
        apply_sprite_property(:y, @values[:y])
      when :spawn_r_offset, :spawn_theta_offset, :spawn_r_multiplier
        dist = (@property_offsets[:spawn_r] || 0) + (@values[:spawn_r_offset] || 0)
        dist *= @values[:spawn_r_multiplier] / 100.0
        dir = (@property_offsets[:spawn_theta] || 0) + (@values[:spawn_theta_offset] || 0)
        @values[:spawn_x_offset] = dist * Math.cos(dir * Math::PI / 180)
        @values[:spawn_x_offset] -= @property_offsets[:spawn_x] || 0
        @values[:spawn_y_offset] = -dist * Math.sin(dir * Math::PI / 180)
        @values[:spawn_y_offset] -= @property_offsets[:spawn_y] || 0
        apply_sprite_property(:x, @values[:x])
        apply_sprite_property(:y, @values[:y])
      when :z
        value += @values[:auto_movement_z] || 0   # Used by emitters
        value += @property_offsets[property] || 0
        value += @emitter_params[:z] || 0
        if @foe_invert_z
          if @focus_z.is_a?(Array)
            value = GameData::Animation::PROPERTY_RANGES[:z].inject(0) { |s, v| s + v } + GameData::Animation::USER_AND_TARGET_SEPARATION[2] - value
          else
            value *= -1
          end
        end
        AnimationPlayer::Helper.apply_z_focus_to_sprite(@sprite[0], value, @focus_z)
        apply_sprite_property(:z2, @values[:z2])
        (@tiled_sprites || []).each { |spr| spr.z = @sprite[0].z }
      when :z2
        @sprite[1].z = @sprite[0].z + value if @sprite[1]
      when :zoom_x
        value += @property_offsets[property] || 0
        value *= @emitter_params[:zoom_multiplier] || 1
        value *= @emitter_params[:zoom_mult] || 1
        value *= @emitter_params[:zoom_x_mult] || 1
        @sprite[0].zoom_x = value / 100.0
        apply_sprite_property(:zoom_x2, @values[:zoom_x2])
      when :zoom_x2
        @sprite[1].zoom_x = @sprite[0].zoom_x * value / 100.0 if @sprite[1]
      when :zoom_y
        value += @property_offsets[property] || 0
        value *= @emitter_params[:zoom_multiplier] || 1
        value *= @emitter_params[:zoom_mult] || 1
        value *= @emitter_params[:zoom_y_mult] || 1
        @sprite[0].zoom_y = value / 100.0
        apply_sprite_property(:zoom_y2, @values[:zoom_y2])
      when :zoom_y2
        @sprite[1].zoom_y = @sprite[0].zoom_y * value / 100.0 if @sprite[1]
      when :angle
        if @initial_angle == :always_particle_to_focus
          apply_sprite_property_override(:angle)
        else
          value += @property_offsets[property] || 0
          value += @emitter_params[:angle] || 0
          @sprite[0].angle = value
        end
        @sprite[0].angle *= -1 if @random_invert_angle
        apply_sprite_property(:angle2, @values[:angle2])
      when :angle2
        if @sprite[1]
          new_val = value
          new_val *= -1 if @random_invert_angle
          @sprite[1].angle = @sprite[0].angle + new_val
        end
      when :flip
        @sprite[0].mirror = value
        @sprite[0].mirror = !@sprite[0].mirror if @foe_flip
        @sprite[0].mirror = !@sprite[0].mirror if @random_invert_flip
        apply_sprite_property(:flip2, @values[:flip2])
        (@tiled_sprites || []).each { |spr| spr.mirror = @sprite[0].mirror }
      when :flip2
        if @sprite[1]
          @sprite[1].mirror = @sprite[0].mirror
          @sprite[1].mirror = !@sprite[1].mirror if value
        end
      when :visible
        @sprite.each { |spr| spr.visible = !@forceInvisibility && value }
        (@tiled_sprites || []).each { |spr| spr.visible = !@forceInvisibility && value }
      when :opacity
        value += @property_offsets[property] || 0
        value *= @emitter_params[:opacity_multiplier] || 1
        @sprite[0].opacity = value
        apply_sprite_property(:opacity2, @values[:opacity2]) if @sprite[1]
        (@tiled_sprites || []).each { |spr| spr.opacity = @sprite[0].opacity }
      when :opacity2
        if @sprite[1]
          @sprite[1].opacity = @sprite[0].opacity + (value * (@emitter_params[:opacity_multiplier] || 1))
        end
      when :color
        # el valor por defecto ("00000000") no debe quitar el tinte de Teras/Dyna del battler.
        base = is_battler_sprite? ? AnimV22Battle.base_color_for(@sprite[0]) : nil
        if base
          @sprite[0].color = AnimV22Battle.blend_over(base, AnimV22Color.from_rgb(value))
        else
          @sprite[0].color = AnimV22Color.from_rgb(value)
        end
        (@tiled_sprites || []).each { |spr| spr.color = AnimV22Color.from_rgb(value) }
      when :color2
        @sprite[1].color = AnimV22Color.from_rgb(value) if @sprite[1]
      when :tone
        @sprite[0].tone = AnimV22Tone.from_rgbg(value)
        (@tiled_sprites || []).each { |spr| spr.tone = AnimV22Tone.from_rgbg(value) }
      when :tone2
        @sprite[1].tone = AnimV22Tone.from_rgbg(value) if @sprite[1]
      when :invert_color
        @sprite[0].invert = value
        apply_sprite_property(:invert_color2, @values[:invert_color2])
        (@tiled_sprites || []).each { |spr| spr.invert = @sprite[0].invert }
      when :invert_color2
        if @sprite[1]
          @sprite[1].invert = @sprite[0].invert
          @sprite[1].invert = !@sprite[1].invert if value
        end
      when :frame
        value += @property_offsets[property] || 0
        @sprite[0].src_rect.x = value.floor * @sprite[0].src_rect.width
      when :frame2
        @sprite[1].src_rect.x = value.floor * @sprite[1].src_rect.width if @sprite[1]
      when :blending
        @sprite[0].blend_type = value
        (@tiled_sprites || []).each { |spr| spr.blend_type = value }
      when :blending2
        @sprite[1].blend_type = value if @sprite[1]
      when :mask_blending
        AnimV22Mask.set(@sprite[0], :pattern_blend_type, value)
      when :mask_opacity
        AnimV22Mask.set(@sprite[0], :pattern_opacity, value)
      when :mask_x
        AnimV22Mask.set(@sprite[0], :pattern_scroll_x, value)
      when :mask_y
        AnimV22Mask.set(@sprite[0], :pattern_scroll_y, value)
      when :mask_zoom_x
        AnimV22Mask.set(@sprite[0], :pattern_zoom_x, value / 100.0)
      when :mask_zoom_y
        AnimV22Mask.set(@sprite[0], :pattern_zoom_y, value / 100.0)
      end
    rescue NoMethodError => e
      AnimV22Compat.unsupported(property, e)
    end
  end

  def apply_sprite_property_override(property)
    case property
    when :angle
      # NOTE: As with everything else, an angle of 0 corresponds to right, and
      #       the angle increases anticlockwise. Most directional particles
      #       (e.g. needles) point up and will need rotating by 270 degrees to
      #       get them to point towards the focus.
      return if @initial_angle != :always_particle_to_focus
      # Get coordinates
      sprite_x = @sprite[0].x
      sprite_y = @sprite[0].y
      target_x = (@focus_xy.length == 2) ? @focus_xy[1][0] : @focus_xy[0][0]
      target_x += @offset_xy[0]
      target_y = (@focus_xy.length == 2) ? @focus_xy[1][1] : @focus_xy[0][1]
      target_y += @offset_xy[1]
      # Recalculate angle
      @sprite[0].angle = AnimationPlayer::Helper.angle_between(sprite_x, sprite_y, target_x, target_y)
      @sprite[0].angle += @property_offsets[property] || 0
      @sprite[0].angle += @values[:angle]
      apply_sprite_property(:angle2, @values[:angle2])
    end
  end

  # elapsed_time is in seconds since the start of the animation.
  def update(elapsed_time)
    changed_properties = []
    @processes.each do |process|
      next if process[1] > elapsed_time   # Not due to start yet
      next if process[5] == false   # Process has already fully happened
      start_process(process)
      update_process_value(process, elapsed_time)
      changed_properties.push(process[0])   # Record property as having changed
    end
    # Update constantly recalculated values, i.e. x/y for emitted sprites
    update_emitter_type_properties(elapsed_time, changed_properties)
    # Apply changed values to sprite
    update_sprite(changed_properties) if !changed_properties.empty?
  end
end

#===============================================================================
#
#===============================================================================
class AnimationPlayer::Emitter
  attr_accessor :slowdown
  attr_accessor :emitter_position_polar_coordinates, :emitter_spawn_polar_coordinates
  attr_accessor :no_user, :no_target
  attr_reader   :particle_sprites
  attr_accessor :forceInvisibilities

  # These properties are used by individual ParticleSprites spawned by this
  # emitter, and aren't used by the emitter itself so don't need updating here.
  PARTICLE_PROPERTIES = [:frame, :frame2,
                         :blending, :blending2,
                         :flip, :flip2,
                         :x, :x2, :y, :y2, :r, :theta, :z, :z2,
                         :spawn_x_offset, :spawn_x_multiplier, :spawn_y_offset, :spawn_y_multiplier,
                         :spawn_r_offset, :spawn_r_multiplier, :spawn_theta_offset,
                         :radius_x, :radius_y, :radius_z,
                         :zoom_x, :zoom_x2, :zoom_y, :zoom_y2,
                         :angle, :angle2,
                         :visible,
                         :opacity, :opacity2,
                         :color, :color2, :tone, :tone2,
                         :invert_color, :invert_color2,
                         :mask_blending,
                         :mask_opacity,
                         :mask_x, :mask_y,
                         :mask_zoom_x, :mask_zoom_y]

  def initialize(viewport, particle, fps)
    @viewport = viewport
    @particle = particle
    @fps = fps
    @processes = []
    @emitter_processes = []
    @particle_sprites = []
    initialize_values
    @next_emission = -1   # Time in seconds of the next emission
    @time_between_emissions = 1.0 / (@particle[:emitter_rate] || GameData::Animation::PARTICLE_DEFAULT_VALUES[:emitter_rate])
  end

  def initialize_values
    @values = GameData::Animation::PARTICLE_KEYFRAME_DEFAULT_VALUES.clone
  end

  def dispose
    @particle_sprites.each { |particle| (particle ? particle.dispose : nil) }
    @particle_sprites.clear
  end

  #-----------------------------------------------------------------------------

  def name
    return @particle[:name]
  end

  # If the particle's focus is :user_and_target, this will return the user's
  # index.
  def index_of_particle_focus(target_idx = -1)
    ret = -1
    if GameData::Animation::FOCUS_TYPES_WITH_USER.include?(@particle[:focus])
      ret = @user.index
    elsif GameData::Animation::FOCUS_TYPES_WITH_TARGET.include?(@particle[:focus])
      ret = target_idx
    end
    return ret
  end

  #-----------------------------------------------------------------------------

  def set_user_and_targets(user, targets)
    @user = user
    @targets = targets
  end

  def set_sprites(sprites)
    @sprites = sprites
  end

  def set_battler_filenames(battler_filenames)
    @battler_filenames = battler_filenames
  end

  def set_focus_coords(user_coords, target_coords)
    @user_coords = user_coords
    @target_coords = target_coords
  end

  def set_side_sizes(side_sizes)
    @side_sizes = side_sizes
  end

  #-----------------------------------------------------------------------------

  # start_time is in seconds.
  def add_set_process(property, start_time, value)
    add_move_process(property, start_time, 0, value, :none)
  end

  # start_time and duration are in seconds.
  def add_move_process(property, start_time, duration, value, interpolation = :linear)
    # First nil is progress (nil = not started, true = running, false = finished)
    # Second nil is start value (set when the process starts running)
    @processes.push([property, start_time, duration, value, interpolation, nil, nil])
  end

  def delete_processes(property)
    @processes.delete_if { |process| process[0] == property }
  end

  # start_time is in seconds.
  def add_emitter_set_process(property, start_time, value)
    add_emitter_move_process(property, start_time, 0, value, :none)
  end

  # start_time and duration are in seconds.
  def add_emitter_move_process(property, start_time, duration, value, interpolation = :linear)
    # First nil is progress (nil = not started, true = running, false = finished)
    # Second nil is start value (set when the process starts running)
    @emitter_processes.push([property, start_time, duration, value, interpolation, nil, nil])
  end

  # Sets the initial properties of all sprites, and marks all processes as not
  # yet started.
  def reset_processes
    dispose   # This doesn't dispose self, only the ParticleSprites
    initialize_values
    @emitter_processes.each { |process| process[5] = nil }
  end

  #-----------------------------------------------------------------------------

  def emit_new_particles(elapsed_time)
    return if @next_emission < 0
    loop do
      break if @next_emission > elapsed_time   # In the future
      if emitting_at?(@next_emission)
        if GameData::Animation::FOCUS_TYPES_WITH_TARGET.include?(@particle[:focus]) && !@target_coords.empty?
          # One sprite per target
          one_per_side = [:target_side_foreground, :target_side_background].include?(@particle[:focus])
          sides_covered = []
          @target_coords.each_with_index do |target, i|
            next if !target
            next if one_per_side && sides_covered.include?(i % 2)
            (@particle[:emitter_intensity] || 1).times do
              create_particle_sprite(i)
            end
            sides_covered.push(i % 2)
          end
        else
          # One sprite
          (@particle[:emitter_intensity] || 1).times do
            create_particle_sprite
          end
        end
      end
      @next_emission += @time_between_emissions * @slowdown
    end
    @next_emission = -1 if !@values[:emitting]
  end

  def emitting_at?(time)
    return @values[:emitting]
  end

  #-----------------------------------------------------------------------------

  # @next_emission is the time the sprite is being emitted.
  def create_particle_sprite(target_idx = -1)
    particle_sprite = AnimationPlayer::ParticleSprite.new(self.name)
    particle_sprite.slowdown = @slowdown
    particle_sprite.emitter_params[:type] = @particle[:emitter_type]
    particle_sprite.emitter_params[:start_time] = @next_emission
    @particle_sprites.push(particle_sprite)
    create_particle_sprite_assign_sprite(particle_sprite, target_idx)
    create_particle_sprite_set_coordinates(particle_sprite, target_idx)
    create_particle_sprite_set_flips(particle_sprite, target_idx)
    create_particle_sprite_set_movement_values(particle_sprite, target_idx)
    create_particle_sprite_set_base_property_offsets(particle_sprite, target_idx)
    create_particle_sprite_add_commands(particle_sprite, target_idx)
  end

  def create_particle_sprite_assign_sprite(particle_sprite, target_idx = -1)
    # Get/create a sprite
    sprite = nil
    sprite2 = nil
    is_battler_sprite = false
    case @particle[:name]
    when "User"
      sprite = @sprites["pokemon#{@user.index}"]
      is_battler_sprite = true
    when "Target"
      sprite = @sprites["pokemon#{target_idx}"]
      is_battler_sprite = true
    when "SE"
      # Intentionally no sprite created
    else
      sprite = Sprite.new(@viewport)
    end
    return if sprite.nil?
    # Apply sprite to particle sprite
    particle_sprite.set_sprite(sprite, is_battler_sprite)
    if @particle[:second_layer]
      sprite2 = Sprite.new(@viewport)
      particle_sprite.set_sprite(sprite2, false)
    end
    # Set sprite's graphic and ox/oy
    if !is_battler_sprite
      AnimationPlayer::Helper.set_bitmap_and_origin(
        @particle, sprite, (@user ? @user.index : nil), target_idx,
        @battler_filenames[(@user ? @user.index : nil) || -1], @battler_filenames[target_idx]
      )
      AnimationPlayer::Helper.set_bitmap_and_origin(
        @particle, sprite2, (@user ? @user.index : nil), target_idx,
        @battler_filenames[(@user ? @user.index : nil) || -1], @battler_filenames[target_idx]
      )
    end
    case @particle[:graphic]
    when "USER", "USER_OPP", "USER_FRONT", "USER_BACK"
      particle_sprite.forceInvisibility = @forceInvisibilities[@user.index]
    when "TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"
      particle_sprite.forceInvisibility = @forceInvisibilities[target_idx]
    end
    if sprite && (@particle[:mask_graphic] || "") != ""
      if sprite.respond_to?(:pattern=)
        sprite.pattern = RPG::Cache.load_bitmap("Graphics/Battle animations/", @particle[:mask_graphic] || "")
      else
        AnimV22Mask.set_graphic(sprite, @particle[:mask_graphic] || "")
      end
    end
  end

  # Calculate x/y/z focus values and additional x/y modifier and pass them all
  # to particle_sprite.
  def create_particle_sprite_set_coordinates(particle_sprite, target_idx = -1)
    particle_sprite.focus_xy = AnimationPlayer::Helper.get_xy_focus(
      @particle, (@user ? @user.index : nil), target_idx, @user_coords, @target_coords[target_idx], @side_sizes
    )
    particle_sprite.offset_xy = AnimationPlayer::Helper.get_xy_offset(@particle, (particle_sprite.sprite) ? particle_sprite.sprite[0] : nil)
    particle_sprite.focus_z = AnimationPlayer::Helper.get_z_focus(@particle, (@user ? @user.index : nil), target_idx)
    if @emitter_position_polar_coordinates
      particle_sprite.set_base_property_offset(:emitter_x, (@values[:emitter_r] * Math.cos(@values[:emitter_theta] * Math::PI / 180)).round)
      particle_sprite.set_base_property_offset(:emitter_y, (-@values[:emitter_r] * Math.sin(@values[:emitter_theta] * Math::PI / 180)).round)
    else
      particle_sprite.set_base_property_offset(:emitter_x, @values[:emitter_x])
      particle_sprite.set_base_property_offset(:emitter_y, @values[:emitter_y])
    end
  end

  # Set whether properties should be inverted/flipped, including if the
  # particle's target is on the opposing side.
  def create_particle_sprite_set_flips(particle_sprite, target_idx = -1)
    # Random inverts/flips
    particle_sprite.random_invert_angle = true if @particle[:random_invert_angle] && rand(2) == 0
    particle_sprite.random_invert_flip = true if @particle[:random_invert_flip] && rand(2) == 0
    # Inverts/flips if the focus is on the opposing side
    relative_to_index = index_of_particle_focus(target_idx)
    if (relative_to_index >= 0 && relative_to_index.odd?) ||
       (relative_to_index < 0 && !@no_user && @user.index.odd?)
      particle_sprite.foe_invert_z = @particle[:foe_invert_z]
      if !GameData::Animation::FOCUS_TYPES_WITH_USER_AND_TARGET.include?(@particle[:focus])
        particle_sprite.foe_invert_x = @particle[:foe_invert_x]
        particle_sprite.foe_invert_y = @particle[:foe_invert_y]
        particle_sprite.foe_flip     = @particle[:foe_flip]
      end
    end
  end

  def create_particle_sprite_set_movement_values(particle_sprite, target_idx = -1)
    [
      [:emit_speed, :speed],
      [:emit_direction, :direction],
      [:emit_gravity, :gravity],
      [:emit_deceleration, :deceleration],
      [:emit_period_x, :period_x],
      [:emit_period_y, :period_y],
      [:emit_period_z, :period_z]
    ].each do |property|
      val = @values[property[0]]
      val_range = @values[(property[0].to_s + "_range").to_sym]
      val += rand(-val_range, val_range) if val_range > 0
      particle_sprite.emitter_params[property[1]] = val
    end
    # Periods
    particle_sprite.emitter_params[:period_x] /= 100.0
    particle_sprite.emitter_params[:period_y] /= 100.0
    particle_sprite.emitter_params[:period_z] /= 100.0
    # Radius/zoom random percentage modifiers (they're turned into multipliers)
    [
      [:emit_radius_x_range, :radius_x_mult],
      [:emit_radius_y_range, :radius_y_mult],
      [:emit_radius_z_range, :radius_z_mult],
      [:emit_zoom_range, :zoom_mult],
      [:emit_zoom_x_range, :zoom_x_mult],
      [:emit_zoom_y_range, :zoom_y_mult]
    ].each do |property|
      val = @values[property[0]]
      val = rand(-val, val) if val > 0
      particle_sprite.emitter_params[property[1]] = (val + 100) / 100.0
    end
    # Clockwise
    particle_sprite.emitter_params[:clockwise] = @values[:emit_clockwise]
    # Offsets
    particle_sprite.emitter_params[:z] = @values[:emit_z_offset] || 0
    particle_sprite.emitter_params[:angle] = @values[:emit_angle_offset] || 0
    # Multipliers
    particle_sprite.emitter_params[:x_multiplier] = @values[:emit_x_multiplier] / 100.0
    particle_sprite.emitter_params[:y_multiplier] = @values[:emit_y_multiplier] / 100.0
    particle_sprite.emitter_params[:zoom_multiplier] = @values[:emit_zoom_multiplier] / 100.0
    particle_sprite.emitter_params[:opacity_multiplier] = @values[:emit_opacity_multiplier] / 100.0
    # X/Y speed
    speed = particle_sprite.emitter_params[:speed]
    angle = particle_sprite.emitter_params[:direction]
    speed_x = speed * Math.cos(angle * Math::PI / 180)
    speed_y = -speed * Math.sin(angle * Math::PI / 180)
    particle_sprite.emitter_params[:speed_x] = speed_x
    particle_sprite.emitter_params[:speed_y] = speed_y
    # X/Y deceleration
    deceleration = particle_sprite.emitter_params[:deceleration]
    decel_x = deceleration * Math.cos(angle * Math::PI / 180).abs
    decel_y = deceleration * Math.sin(angle * Math::PI / 180).abs
    decel_x *= -1 if particle_sprite.emitter_params[:speed_x] > 0
    decel_y *= -1 if particle_sprite.emitter_params[:speed_y] > 0
    particle_sprite.emitter_params[:deceleration_x] = decel_x
    particle_sprite.emitter_params[:deceleration_y] = decel_y
  end

  def create_particle_sprite_set_base_property_offsets(particle_sprite, target_idx = -1)
    # Spawn X, spawn Y
    if @emitter_spawn_polar_coordinates
      start_r = @values[:spawn_r]
      start_r_range = @values[:spawn_r_range]
      start_r += rand(-start_r_range, start_r_range) if start_r_range > 0
      start_theta = @values[:spawn_theta]
      start_theta_range = @values[:spawn_theta_range]
      start_theta += rand(-start_theta_range, start_theta_range) if start_theta_range > 0
      start_x = (start_r * Math.cos(start_theta * Math::PI / 180)).round
      start_y = (-start_r * Math.sin(start_theta * Math::PI / 180)).round
      particle_sprite.set_base_property_offset(:spawn_r, start_r)
      particle_sprite.set_base_property_offset(:spawn_theta, start_theta)
    else
      start_x = @values[:spawn_x]
      start_x_range = @values[:spawn_x_range]
      start_x += rand(-start_x_range, start_x_range) if start_x_range > 0
      start_y = @values[:spawn_y]
      start_y_range = @values[:spawn_y_range]
      start_y += rand(-start_y_range, start_y_range) if start_y_range > 0
    end
    particle_sprite.set_base_property_offset(:spawn_x, start_x)
    particle_sprite.set_base_property_offset(:spawn_y, start_y)
    # Angle
    particle_sprite.initial_angle = @particle[:initial_angle] || :none
    relative_to_index = index_of_particle_focus(target_idx)
    if relative_to_index >= 0
      case @particle[:initial_angle] || :none
      when :particle_to_focus
        x_from_focus = (particle_sprite.emitter_params[:emitter_x] || 0) + start_x
        y_from_focus = (particle_sprite.emitter_params[:emitter_y] || 0) + start_y
        val = AnimationPlayer::Helper.initial_angle_between(
          [x_from_focus, y_from_focus], particle_sprite.focus_xy, particle_sprite.offset_xy
        )
        particle_sprite.set_base_property_offset(:angle, val)
      when :emitter_to_focus
        val = AnimationPlayer::Helper.initial_angle_between(
          @particle, particle_sprite.focus_xy, particle_sprite.offset_xy
        )
        particle_sprite.set_base_property_offset(:angle, val)
      end
    end
    # Angle depends on the movement direction, or if that isn't set, where the
    # particle is spawned relative to the emitter (pointing away from the
    # emitter)
    case @particle[:initial_angle] || :none
    when :emitted_direction
      if (!@particle[:emit_direction] || @particle[:emit_direction].empty?) &&
         (!@particle[:emit_direction_range] || @particle[:emit_direction_range].empty?)
        ang = (Math.atan2(-start_y, start_x.to_f) * 180 / Math::PI).round   # Direction away from emitter
      else
        ang = particle_sprite.emitter_params[:direction]   # Auto-movement direction
      end
      ang *= -1 if particle_sprite.random_invert_angle
      if @values[:emit_x_multiplier] != 100 || @values[:emit_y_multiplier] != 100
        start_x = Math.cos(ang * Math::PI / 180) * @values[:emit_x_multiplier] / 100.0
        start_y = Math.sin(ang * Math::PI / 180) * @values[:emit_y_multiplier] / 100.0
        if start_x == 0
          ang = (start_y > 0) ? 270 : 90
        else
          ang = Math.atan(start_y / start_x) * 180 / Math::PI
        end
        ang += 180 if start_x < 0
      end
      particle_sprite.set_base_property_offset(:angle, ang)
    end
    # Randomization of angle
    if @particle[:random_angle_range] && @particle[:random_angle_range] != GameData::Animation::PARTICLE_KEYFRAME_DEFAULT_VALUES[:random_angle_range]
      ang = rand(-@particle[:random_angle_range], @particle[:random_angle_range])
      particle_sprite.set_base_property_offset(:angle, (particle_sprite.property_offsets[:angle] || 0) + ang)
    end
  end

  # NOTE: @processes assume the first keyframe is 0.
  def create_particle_sprite_add_commands(particle_sprite, target_idx = -1)
    # Find earliest command and add certain command then to account for
    # randomness added above
    if !particle_sprite.is_battler_sprite?
      if AnimationPlayer::Helper.get_first_command_frame(@particle, PARTICLE_PROPERTIES) >= 0
        [:x, :y, :r, :theta, :z, :zoom_x, :zoom_y, :angle, :flip, :opacity].each do |property|
          next if [:x, :y].include?(property) && @particle[:polar_coordinates]
          next if [:r, :theta].include?(property) && !@particle[:polar_coordinates]
          particle_sprite.add_set_process(property, @next_emission, GameData::Animation::PARTICLE_KEYFRAME_DEFAULT_VALUES[property])
        end
        particle_sprite.add_set_process(:visible, @next_emission, true)
      end
      # Apply random frame
      if @particle[:random_frame_max] && @particle[:random_frame_max] > 0
        particle_sprite.add_set_process(:frame, @next_emission, rand(@particle[:random_frame_max] + 1))
      end
    end
    # Add all commands
    @processes.each do |cmd|
      if cmd[2] > 0
        particle_sprite.add_move_process(cmd[0], @next_emission + cmd[1], cmd[2], cmd[3], cmd[4] || :linear)
      elsif particle_sprite.sprite
        particle_sprite.add_set_process(cmd[0], @next_emission + cmd[1], cmd[3])
      end
    end
  end

  #-----------------------------------------------------------------------------

  def start_process(process)
    return if !process[5].nil?
    process[6] = @values[process[0]]
    process[5] = true
  end

  def update_process_value(process, elapsed_time)
    # SetXYZ
    if process[2] == 0
      @values[process[0]] = process[3]
      process[5] = false   # Mark process as finished
      # Change last emission time if appropriate
      @next_emission = process[1] if process[0] == :emitting && @values[process[0]]
      return
    end
    # MoveXYZ
    case process[0]
    when :color
      new_val = []
      4.times do |i|   # R, G, B, A
        start_val = process[6][2 * i, 2].to_i(16)
        end_val = process[3][2 * i, 2].to_i(16)
        val = AnimationPlayer::Helper.interpolate(
          process[4], start_val, end_val, process[2],
          process[1], elapsed_time
        )
        new_val.push(sprintf("%02X", val))
      end
      @values[process[0]] = new_val.join
    when :tone
      new_val = []
      4.times do |i|   # R, G, B, G
        start_val = process[6][3 * i, 3].to_i(16)
        end_val = process[3][3 * i, 3].to_i(16)
        val = AnimationPlayer::Helper.interpolate(
          process[4], start_val, end_val, process[2],
          process[1], elapsed_time
        )
        new_val.push(((val >= 0) ? "+" : "-") + sprintf("%02X", val.abs))
      end
      @values[process[0]] = new_val.join
    else
      @values[process[0]] = AnimationPlayer::Helper.interpolate(
        process[4], process[6], process[3], process[2],
        process[1], elapsed_time
      )
    end
    # Mark process as finished (if it has)
    process[5] = false if elapsed_time >= process[1] + process[2]
  end

  # elapsed_time is in seconds since the start of the animation.
  def update(elapsed_time)
    # Update emitter property values
    changed_properties = []
    @emitter_processes.each do |process|
      next if process[1] > elapsed_time   # Not due to start yet
      next if process[5] == false   # Process has already fully happened
      start_process(process)
      update_process_value(process, elapsed_time)
      changed_properties.push(process[0])   # Record property as having changed
    end
    # Check whether new particles need to be emitted, and do so
    emit_new_particles(elapsed_time)
    # Update all particles/sprites
    @particle_sprites.each { |particle| particle.update(elapsed_time) }
  end
end

#===============================================================================
# Methods used by both AnimationPlayer and AnimationEditor::Canvas.
#===============================================================================
module AnimationPlayer::Helper
  # las copias USER/TARGET (imagenes residuales) usan el bitmap y la apariencia
  # reales del battler (escala, zoom, espejo, recorte), no el archivo sin escalar.
  def self.copy_battler_look(dst, src)
    return if !dst || !src || !src.bitmap
    dst.bitmap = src.bitmap
    dst.zoom_x = src.zoom_x
    dst.zoom_y = src.zoom_y
    dst.mirror = src.mirror if src.respond_to?(:mirror) && dst.respond_to?(:mirror=)
    if src.respond_to?(:src_rect) && src.src_rect && dst.respond_to?(:src_rect=)
      sr = src.src_rect
      dst.src_rect = Rect.new(sr.x, sr.y, sr.width, sr.height)
    end
  end

  BATTLE_MESSAGE_BAR_HEIGHT = 96   # NOTE: You shouldn't need to change this.

  module_function

  # Returns the duration of the animation in frames (1/20ths of a second).
  def get_duration(particles)
    ret = 0
    particles.each do |particle|
      if (particle[:emitter_type] || :none) == :none
        particle.each_pair do |property, value|
          next if !value.is_a?(Array) || value.empty?
          max = get_last_command_frame(particle)
          ret = max if ret < max
        end
      else   # Emitter
        if particle[:emitting]
          particle_start = get_first_command_frame(particle, AnimationPlayer::Emitter::PARTICLE_PROPERTIES)
          particle_end = get_last_command_frame(particle, AnimationPlayer::Emitter::PARTICLE_PROPERTIES)
          max = 0
          particle[:emitting].each do |cmd|
            max = cmd[0] + cmd[1] if max < cmd[0] + cmd[1]
          end
          ret = [ret, max + (particle_end - particle_start)].max
        end
      end
    end
    return ret
  end

  # Returns the frame that the particle has its earliest command.
  # whitelist_properties is used by emitters.
  def get_first_command_frame(particle, whitelist_properties = nil)
    ret = -1
    particle.each_pair do |property, cmds|
      next if whitelist_properties && !whitelist_properties.include?(property)
      next if !cmds.is_a?(Array) || cmds.empty?
      cmds.each do |cmd|
        ret = cmd[0] if ret < 0 || ret > cmd[0]
      end
    end
    return (ret >= 0) ? ret : 0
  end

  # Returns the frame that the particle has (the end of) its latest command.
  def get_last_command_frame(particle, whitelist_properties = nil)
    ret = -1
    particle.each_pair do |property, cmds|
      next if whitelist_properties && !whitelist_properties.include?(property)
      next if !cmds.is_a?(Array) || cmds.empty?
      cmds.each do |cmd|
        ret = cmd[0] + cmd[1] if ret < cmd[0] + cmd[1]
      end
    end
    return ret
  end

  #-----------------------------------------------------------------------------

  def get_xy_focus(particle, user_index, target_index, user_coords, target_coords, side_sizes)
    ret = nil
    case particle[:focus]
    when :foreground, :midground, :background
      # No battler to focus on; focus point is the top left of the screen
    when :user
      ret = [user_coords.clone]
    when :user_position
      ret = [[user_coords[0], AnimV22Battle.pbBattlerPosition(user_index, side_sizes[user_index % 2])[1]]]
    when :target
      ret = [target_coords.clone]
    when :target_position
      ret = [[target_coords[0], AnimV22Battle.pbBattlerPosition(target_index, side_sizes[target_index % 2])[1]]]
    when :user_and_target
      ret = [user_coords.clone, target_coords.clone]
    when :user_position_and_target
      ret = [[user_coords[0], AnimV22Battle.pbBattlerPosition(user_index, side_sizes[user_index % 2])[1]],
             target_coords.clone]
    when :user_and_target_position
      ret = [user_coords.clone,
             [target_coords[0], AnimV22Battle.pbBattlerPosition(target_index, side_sizes[target_index % 2])[1]]]
    when :user_position_and_target_position
      ret = [[user_coords[0], AnimV22Battle.pbBattlerPosition(user_index, side_sizes[user_index % 2])[1]],
             [target_coords[0], AnimV22Battle.pbBattlerPosition(target_index, side_sizes[target_index % 2])[1]]]
    when :user_side_foreground, :user_side_background
      ret = [AnimV22Battle.pbBattlerPosition(user_index)]
    when :non_user_side_foreground, :non_user_side_background
      ret = [AnimV22Battle.pbBattlerPosition(user_index + 1)]
    when :target_side_foreground, :target_side_background
      ret = [AnimV22Battle.pbBattlerPosition(target_index)]
    when :user_and_other_side
      ret = [user_coords.clone, AnimV22Battle.pbBattlerPosition(user_index + 1)]
    end
    return ret
  end

  def get_xy_offset(particle, sprite)
    ret = [0, 0]
    case particle[:graphic]
    when "USER", "USER_OPP", "USER_FRONT", "USER_BACK",
         "TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"
      ret[1] += sprite.bitmap.height / 2 if (sprite ? sprite.bitmap : nil)
    end
    return ret
  end

  # property is :x or :y.
  def apply_xy_value_using_focus_to_sprite(sprite, property, value, focus)
    result = value
    coord_idx = (property == :x) ? 0 : 1
    if focus
      if focus.length == 2
        distance = GameData::Animation::USER_AND_TARGET_SEPARATION
        result = focus[0][coord_idx] + ((value.to_f / distance[coord_idx]) * (focus[1][coord_idx] - focus[0][coord_idx])).to_i
      else
        result = value + focus[0][coord_idx]
      end
    end
    case property
    when :x then sprite.x = result
    when :y then sprite.y = result
    end
  end

  #-----------------------------------------------------------------------------

  # Returns either a number or an array of two numbers.
  def get_z_focus(particle, user_index, target_index)
    ret = 0
    case particle[:focus]
    when :foreground
      ret = 2000
    when :midground
      ret = 1000
    when :background
      # NOTE: No change.
    when :user, :user_position
      ret = 1000 + ((100 * ((user_index / 2) + 1)) * ((user_index.even?) ? 1 : -1))
    when :target, :target_position
      ret = 1000 + ((100 * ((target_index / 2) + 1)) * ((target_index.even?) ? 1 : -1))
    when :user_and_target, :user_position_and_target, :user_and_target_position,
         :user_position_and_target_position
      user_pos = 1000 + ((100 * ((user_index / 2) + 1)) * ((user_index.even?) ? 1 : -1))
      target_pos = 1000 + ((100 * ((target_index / 2) + 1)) * ((target_index.even?) ? 1 : -1))
      ret = [user_pos, target_pos]
    when :user_side_foreground, :target_side_foreground
      this_idx = (particle[:focus] == :user_side_foreground) ? user_index : target_index
      ret = 1000
      ret += 1000 if this_idx.even?   # On player's side
    when :user_side_background, :target_side_background
      this_idx = (particle[:focus] == :user_side_background) ? user_index : target_index
      ret = 1000 if this_idx.even?   # On player's side
    when :non_user_side_foreground
      ret = 1000
      ret += 1000 if user_index.odd?   # User is on foe's side
    when :non_user_side_background
      ret = 1000 if user_index.odd?   # User is on foe's side
    when :user_and_other_side   # Other side's foreground
      user_pos = 1000 + ((100 * ((user_index / 2) + 1)) * ((user_index.even?) ? 1 : -1))
      side_pos = 1000 + ((user_index.odd?) ? 1000 : 0)
      ret = [user_pos, side_pos]
    end
    return ret
  end

  def apply_z_focus_to_sprite(sprite, z, focus)
    if focus.is_a?(Array)
      distance = GameData::Animation::USER_AND_TARGET_SEPARATION[2]
      if z >= 0
        if focus[0] > focus[1]
          sprite.z = focus[0] + z
        else
          sprite.z = focus[0] - z
        end
      elsif z <= distance
        if focus[0] > focus[1]
          sprite.z = focus[1] + z + distance
        else
          sprite.z = focus[1] - z + distance
        end
      else
        sprite.z = focus[0] + ((z.to_f / distance) * (focus[1] - focus[0])).to_i
      end
    elsif focus
      sprite.z = z + focus
    else
      sprite.z = z
    end
  end

  #-----------------------------------------------------------------------------

  # Returns the direction (an angle) that "to" is from "from". The angle that
  # "from" has to face to be looking at "to".
  def angle_between(from_x, from_y, to_x, to_y)
    diff_x = to_x - from_x
    diff_y = to_y - from_y
    ret = -Math.atan2(diff_y.to_f, diff_x) * 180 / Math::PI
    ret += 360 if ret < 0
    return ret
  end

  # Returns the direction (an angle) that the particle is in from the focus.
  def initial_angle_between(particle, focus, offset)
    particle_x = 0
    particle_y = 0
    focus_x = 0
    focus_y = 0
    if focus
      focus_x = (focus.length == 2) ? focus[1][0] : focus[0][0]
      focus_y = (focus.length == 2) ? focus[1][1] : focus[0][1]
    end
    if particle.is_a?(Array)
      particle_x, particle_y = particle
    else
      coords = [:x, :y]
      coords = [:emitter_x, :emitter_y] if (particle[:emitter_type] || :none) != :none
      coords.each do |property|
        next if !particle[property]
        particle[property].each do |cmd|
          break if cmd[1] > 0
          if property == :x
            particle_x = cmd[2]
          else
            particle_y = cmd[2]
          end
          break
        end
      end
    end
    if focus
      if focus.length == 2
        distance = GameData::Animation::USER_AND_TARGET_SEPARATION
        particle_x = focus[0][0] + ((particle_x.to_f / distance[0]) * (focus[1][0] - focus[0][0])).to_i
        particle_y = focus[0][1] + ((particle_y.to_f / distance[1]) * (focus[1][1] - focus[0][1])).to_i
      else
        particle_x += focus[0][0]
        particle_y += focus[0][1]
      end
    end
    particle_x += offset[0]
    particle_y += offset[1]
    return angle_between(particle_x, particle_y, focus_x, focus_y)
  end

  #-----------------------------------------------------------------------------

  # user_sprites, target_sprites = [front sprite, back sprite]
  def set_bitmap_and_origin(particle, sprite, user_index, target_index, user_sprites, target_sprites)
    return if !sprite || sprite.is_a?(PokemonBattlerSprite)
    case particle[:graphic]
    when "USER", "USER_OPP", "USER_FRONT", "USER_BACK",
         "TARGET", "TARGET_OPP", "TARGET_FRONT", "TARGET_BACK"
      filename = nil
      case particle[:graphic]
      when "USER"
        filename = (user_index.even?) ? user_sprites[1] : user_sprites[0]
      when "USER_OPP"
        filename = (user_index.even?) ? user_sprites[0] : user_sprites[1]
      when "USER_FRONT"
        filename = user_sprites[0]
      when "USER_BACK"
        filename = user_sprites[1]
      when "TARGET"
        filename = (target_index.even?) ? target_sprites[1] : target_sprites[0]
      when "TARGET_OPP"
        filename = (target_index.even?) ? target_sprites[0] : target_sprites[1]
      when "TARGET_FRONT"
        filename = target_sprites[0]
      when "TARGET_BACK"
        filename = target_sprites[1]
      end
      sprite.bitmap = RPG::Cache.load_bitmap("", filename)
      sprite.ox = sprite.bitmap.width / 2
      sprite.oy = sprite.bitmap.height
    else
      sprite.bitmap = RPG::Cache.load_bitmap("Graphics/Battle animations/", particle[:graphic] || "")
      sprite.src_rect.set(0, 0, sprite.bitmap.width, sprite.bitmap.height)
      if [:foreground, :midground, :background].include?(particle[:focus]) &&
         sprite.bitmap.width >= Settings::SCREEN_WIDTH &&
         sprite.bitmap.height >= Settings::SCREEN_HEIGHT - BATTLE_MESSAGE_BAR_HEIGHT
        sprite.ox = 0
        sprite.oy = 0
      elsif sprite.bitmap.width > sprite.bitmap.height * 2
        sprite.src_rect.set(0, 0, sprite.bitmap.height, sprite.bitmap.height)
        sprite.ox = sprite.bitmap.height / 2
        sprite.oy = sprite.bitmap.height / 2
      else
        sprite.ox = sprite.bitmap.width / 2
        sprite.oy = sprite.bitmap.height / 2
      end
      if (particle[:graphic] || "")[/\[\s*bottom\s*\]\s*$/i]   # [bottom] at end of filename
        sprite.oy = sprite.bitmap.height
      end
    end
  end

  def adjust_origin_by_battler_metrics(particle, sprite, index, filename)
    return if sprite.nil?
    # Origin is already [sprite.bitmap.width / 2, sprite.bitmap.height], so just
    # need to apply metrics
    back_sprite = false
    back_sprite = true if ["USER_BACK", "TARGET_BACK"].include?(particle[:graphic])
    back_sprite = true if index.odd? && ["USER_OPP", "TARGET_OPP"].include?(particle[:graphic])
    back_sprite = true if index.even? && ["USER", "TARGET"].include?(particle[:graphic])
    species = filename.gsub("_female", "").gsub("_shadow", "")
    form = 0
    if species[/^(\w+)_(\d+)$/]
      species = $~[1]
      form = $~[2].to_i
    end
    return if !defined?(GameData::SpeciesMetrics)   # BES no tiene métricas de especie (fase 2b)
    metrics = GameData::SpeciesMetrics.get_species_form(species, form)
    return if metrics.nil?
    metrics.apply_metrics_to_sprite(sprite, (back_sprite) ? 0 : 1, false, true)
  end

  #-----------------------------------------------------------------------------

  def interpolate(interpolation, start_val, end_val, duration, start_time, now)
    return start_val if now <= start_time
    return end_val if now >= start_time + duration
    case interpolation
    when :linear
      return lerp(start_val, end_val, duration, start_time, now).to_i
    when :ease_in   # Quadratic
      ret = start_val
      x = (now - start_time) / duration.to_f
      ret += (end_val - start_val) * x * x
      return ret.round
    when :ease_out   # Quadratic
      ret = start_val
      x = (now - start_time) / duration.to_f
      ret += (end_val - start_val) * (1 - ((1 - x) * (1 - x)))
      return ret.round
    when :ease_both   # Quadratic
      ret = start_val
      x = (now - start_time) / duration.to_f
      if x < 0.5
        ret += (end_val - start_val) * x * x * 2
      else
        ret += (end_val - start_val) * (1 - (((-2 * x) + 2) * ((-2 * x) + 2) / 2))
      end
      return ret.round
    when :gravity   # Used by particle emitter
      # end_val is [initial speed, gravity]
      # s = ut + 1/2 at^2
      t = now - start_time
      ret = start_val + (end_val[0] * t) + (end_val[1] * t * t / 2)
      return ret.round
    end
    raise _INTL("Unknown interpolation method {1}.", interpolation)
  end
end

#===============================================================================
#
#===============================================================================
class AnimationPlayer
  UPDATE_ANIMATION_SCRIPTS = AnimV22Hash.new   # Called each frame while playing
  END_ANIMATION_SCRIPTS    = AnimV22Hash.new   # Called when animation ends
end

#===============================================================================
# These are scripts run by AnimationPlayer at the end of each update loop while
# an animation is playing. The animation needs to have the name of the script
# written in its "Scripts" property, which is a comma-separated set of script
# names.
#
# Note that player.total_duration is the actual duration multiplied by
# player.slowdown (1=normal speed, 2=half speed, etc.), and is the duration in
# real time rather than as the animation is defined. Slowdown is only a factor
# when playing animations in the Animation Editor. "time" is as the animation is
# defined (e.g. for an animation lasting 30 frames at 20 FPS, "time" will always
# go from 0.0 to 1.5 no matter the slowdown factor).
#===============================================================================

# Makes the background graphics grayscale during the animation.
AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.add("darkpulse") do |player, time|
  ["battlebg", "playerbase", "foebase"].each do |sprite|
    next if !player.sprites[sprite]
    player.sprites[sprite].tone.set(0, 0, 0, 255)   # Grayscale
  end
end
AnimationPlayer::END_ANIMATION_SCRIPTS.add("darkpulse") do |player|
  ["battlebg", "playerbase", "foebase"].each do |sprite|
    next if !player.sprites[sprite]
    player.sprites[sprite].tone.set(0, 0, 0, 0)   # Back to normal
  end
end

#===============================================================================

# Make each ParticleSprite spawned by an emitter a random color.
AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.add("protect") do |player, time|
  colors = [
    [0, 0, 0, 0],          # White
    [32, 168, 248, 160],   # Blue
    [32, 248, 168, 160]    # Green
  ]
  player.emitters.each do |emitter|
    emitter.particle_sprites.each do |emit_particle|
      next if emit_particle.emitter_params[:color_set]
      emit_particle.sprite[0].color.set(*colors.sample)
      emit_particle.emitter_params[:color_set] = true
    end
  end
end

#===============================================================================

# Make ParticleSprites spawned by emitters called "Feather echo emitter #"
# inherit their original angle from the ParticleSprite called "Feather #".
# NOTE: This can't use the "SetEmitAngleOffset" property because "Feather #"
#       begins with a random angle that can't be referenced except by this code.
# NOTE: Setting emit_particle's angle directly is fine because it doesn't change
#       its angle after being emitted.
AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.add("roost") do |player, time|
  player.emitters.each do |emitter|
    emitter.particle_sprites.each do |emit_particle|
      next if emit_particle.emitter_params[:angle_set]
      next if !emit_particle.name[/Feather echo emitter (\d)/]
      number = $~[1]
      player.particle_sprites.each do |particle|
        next if particle.name != "Feather " + number
        emit_particle.sprite[0].angle = particle.sprite[0].angle
        emit_particle.emitter_params[:angle_set] = true
      end
    end
  end
end

#===============================================================================

# Sets the Substitute doll's x coordinate to be the default x coordinate of the
# position the user is in, rather than the user's x coordinate (which can vary
# depending on the user's sprite metrics).
AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.add("substitute") do |player, time|
  player.particle_sprites.each do |particle|
    next if !particle.name[/Substitute/]
    side_size = 1
    if player.visuals.is_a?(PokeBattle_Scene)
      side_size = player.visuals.battle.pbSideSize(player.user.index)
    elsif (defined?(AnimationEditor::Canvas) && player.visuals.is_a?(AnimationEditor::Canvas))
      side_size = player.visuals.side_size(player.user.index)
    end
    particle.sprite[0].x = AnimV22Battle.pbBattlerPosition(player.user.index, side_size)[0]
  end
end

#===============================================================================

# Make ParticleSprites spawned by emitters called "Star trail emitter #" inherit
# their original color from the ParticleSprite called "Launched star #".
# Make ParticleSprites spawned by emitters called "Hit sparks emitter #" inherit
# their original color from the ParticleSprite called "Hit circle #".
# NOTE: Setting emit_particle's color directly is fine because it doesn't change
#       its color after being emitted.
AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.add("swift") do |player, time|
  player.emitters.each do |emitter|
    emitter.particle_sprites.each do |emit_particle|
      next if emit_particle.emitter_params[:color_set]
      if emit_particle.name[/Star trail emitter (\d)/]
        number = $~[1]
        player.particle_sprites.each do |particle|
          next if particle.name != "Launched star " + number
          emit_particle.sprite[0].color = particle.sprite[0].color
          emit_particle.emitter_params[:color_set] = true
        end
      elsif emit_particle.name[/Hit sparks emitter (\d)/]
        number = $~[1]
        player.particle_sprites.each do |particle|
          next if particle.name != "Hit circle " + number
          emit_particle.sprite[0].color = particle.sprite[0].color
          emit_particle.emitter_params[:color_set] = true
        end
      end
    end
  end
end

#===============================================================================

# Makes all battlers on the side opposite to the user glow purple temporarily.
# The coloring starts at start_time, fades in, remains colored briefly then
# fades away.
AnimationPlayer::UPDATE_ANIMATION_SCRIPTS.add("toxicspikes") do |player, time|
  next if !player.user   # Just in case; there should be a user
  start_time = 34 / 20.0
  next if time < start_time
  fade_time = 7 / 20.0
  linger_time = 1 / 20.0   # Time spent fully colored purple
  mod_time = time - start_time
  side = player.user.idxOwnSide
  # Calculate the color
  if mod_time < fade_time + linger_time   # Fading in
    poison_color = Color.new(168, 0, 248, lerp(0, 160, fade_time, mod_time))
  else   # Fading out
    poison_color = Color.new(168, 0, 248, lerp(160, 0, fade_time, mod_time - fade_time - linger_time))
  end
  # Apply the color to all battlers on the other side
  player.visuals.sprites.each_pair do |id, sprite|
    next if !sprite.is_a?(PokemonBattlerSprite) || (sprite.index & 1) == side
    sprite.color.set(poison_color.red, poison_color.green, poison_color.blue, poison_color.alpha)
  end
end
AnimationPlayer::END_ANIMATION_SCRIPTS.add("toxicspikes") do |player|
  next if !player.user   # Just in case; there should be a user
  side = player.user.idxOwnSide
  player.visuals.sprites.each_pair do |id, sprite|
    next if !sprite.is_a?(PokemonBattlerSprite) || (sprite.index & 1) == side
    sprite.color.set(0, 0, 0, 0)   # Back to normal
  end
end