#===============================================================================
# BES-T ANTILAG
# Mezcla de varias cosas que he encontrado por ahí para crear un antilag efectivo.
# Cumple bastante bien, de ahí haberlo incluido a BES, si diese algun problema, se puede quitar.
#==============================================================================
class Control_Sprite_Character
  
  attr_reader :character
  attr_accessor :disable_update, :force_update
  
  def initialize(viewport, char=nil)
    @viewport = viewport
    if char.is_a?(RPG::Sprite)
      @klass = (@sprite = char).class
      self.character = char.character
    else
      @klass = Sprite_Character
      self.character = char
    end
    @disable_update = false
    @force_update   = false
    update
  end
  
  def character=(char)
    @character = char
    @sprite.character = char unless @sprite.nil?
  end
  
  def allow_update?
    char = @character
    return true if @force_update
    return false if @disable_update || char.nil? 
    condition =   char.character_name != "" 
    condition ||= char.tile_id >= 384
    condition &&= in_screen?
    return condition 
  end
  
  def in_screen?
    char = @character
    return false if char.nil? || @viewport.nil?
    vr = @viewport.rect
    screen_x = (dx=$game_map.display_x) - 4*32*4
    screen_width = dx + vr.width*4 + 4*32*4
    return false if char.real_x <= screen_x
    return false if char.real_x >= screen_width
    screen_y = (dy=$game_map.display_y) - 4*32*4
    screen_height = dy + vr.height*4 + 4*32*4
    return false if char.real_y <= screen_y
    return false if char.real_y >= screen_height
    return true
  end
  
  def is_event?
    return true if @character.is_a?(Game_Event)
    return false 
  end
  
  def update
    if @character && ((is_event? && allow_update?) || !is_event?)
      @sprite = @klass.new(@viewport, @character) if disposed? 
      @sprite.update
      if @sprite.bitmap && (is_event? && !allow_update?)
        dispose 
      end
    else
      dispose 
    end
  end
  
  def dispose
    @sprite.dispose unless disposed?
    @sprite = nil
  end
  
  def disposed?
    return true if !@sprite
    return @sprite.disposed?
  end
  
  def method_missing(sym, *a, &blk)
    @sprite.send(sym, *a, &blk) unless disposed?
  end
end

# ==============================================================================
# PARCHE: CustomTilemap#update
# ==============================================================================
class CustomTilemap

  # Frecuencia de refresco de autotiles animados (en frames).
  # Igual al valor original; subir a 20-24 para mayor rendimiento en mapas
  # con muchos autotiles animados, a costa de animacion algo mas lenta.
  ANTILAG_AT_FRAMES = 16

  alias antilag_ct_update update
  def update
    if @haveGraphicsWH
      @graphicsWidth  = Graphics.width
      @graphicsHeight = Graphics.height
    end
  
    if @oldtone != @tone
      @layer0.tone = @tone
      @flash.tone  = @tone if @flash
      @autosprites.each { |s| s.tone  = @tone  if s.is_a?(Sprite) }
      @tiles.each       { |s| s.tone  = @tone  if s.is_a?(Sprite) }
      @oldtone = @tone.clone
    end
    if @oldcolor != @color
      @layer0.color = @color
      @flash.color  = @color if @flash
      @autosprites.each { |s| s.color = @color if s.is_a?(Sprite) }
      @tiles.each       { |s| s.color = @color if s.is_a?(Sprite) }
      @oldcolor = @color.clone
    end
  
    if @autotiles.changed
      refresh_autotiles
      repaintAutotiles
    end
    refresh_flash   if @flashChanged
    refresh_tileset if @tilesetChanged
  
    @flash.opacity = FlashOpacity[(Graphics.frame_count / 2) % 6] if @flash
  
    pos_changed = !(@oldOx == @ox && @oldOy == @oy &&
                    !@tilesetChanged && !@autotiles.changed)
  
    if @viewport.ox != @oldViewportOx || @viewport.oy != @oldViewportOy
      pos_changed      = true
      @oldViewportOx   = @viewport.ox
      @oldViewportOy   = @viewport.oy
    end
  
    refresh if pos_changed
  
    if (Graphics.frame_count % ANTILAG_AT_FRAMES == 0) || @nowshown
      repaintAutotiles
      refresh(true)   # sin "unless pos_changed"
    end
  
    @nowshown          = false
    @autotiles.changed = false
    @tilesetChanged    = false
  end
end  # class CustomTilemap

# ==============================================================================
# PARCHE: ReflectedSprite#update
# ==============================================================================
class ReflectedSprite

  # Margen en tiles (1 tile = 32 px base, pero las coordenadas internas son x4)
  # con el que consideramos un evento "fuera de pantalla".
  ANTILAG_MARGIN_TILES = 2

  alias antilag_rs_update update
  def update
    return if disposed?

    # Skip rapido si el evento esta claramente fuera de pantalla
    unless _al_reflected_visible?
      if @sprite
        @sprite.dispose
        @sprite = nil
      end
      return
    end

    antilag_rs_update
  end

  private

  def _al_reflected_visible?
    return true unless @event.respond_to?(:real_x) && @event.respond_to?(:real_y)
    map = $game_map
    return true unless map
    # Las coordenadas internas de Game_Map son pixeles * 4
    margin = ANTILAG_MARGIN_TILES * Game_Map::TILEWIDTH * 4
    ex = @event.real_x
    ey = @event.real_y
    dx = map.display_x
    dy = map.display_y
    return (ex >= dx - margin &&
            ex <= dx + Graphics.width  * 4 + margin &&
            ey >= dy - margin &&
            ey <= dy + Graphics.height * 4 + margin)
  end

end  # class ReflectedSprite


#===============================================================================
# ANTILAG - DayNightCache
#===============================================================================

module DayNightCache
  # Cuantos frames entre recalculos. A 40 fps => 1 vez/segundo.
  # Bajar a 20 si el ciclo dia/noche es muy rapido y se nota el retardo.
  REFRESH_INTERVAL = 40

  @cached_tone  = Tone.new(0, 0, 0, 0)
  @last_frame   = -9999
  @valid        = false
  @last_map_id  = nil

  def self.refresh_needed?
    return true if !@valid
    return true if $game_map && @last_map_id != $game_map.map_id
    return (Graphics.frame_count - @last_frame) >= REFRESH_INTERVAL
  end

  # Aplica el tono cacheado al objeto dado (debe responder a .tone y .tone=).
  def self.apply(object)
    if refresh_needed?
      antilag_dnc_original_pbDayNightTint(object)
      @cached_tone.set(object.tone.red, object.tone.green,
                        object.tone.blue, object.tone.gray)
      @last_frame  = Graphics.frame_count
      @last_map_id = $game_map.map_id if $game_map
      @valid       = true
    else
      object.tone.set(@cached_tone.red, @cached_tone.green,
                       @cached_tone.blue, @cached_tone.gray)
    end
  end

  # Fuerza recalculo en el proximo frame (llamar cuando cambia tone de
  # pantalla, cuando se viaja entre mapas, etc.)
  def self.invalidate
    @valid = false
  end
end


#===============================================================================
# PARCHE UNICO de pbDayNightTint
#===============================================================================

# Guardamos el metodo original UNA sola vez, con un nombre que dejamos
# accesible desde DayNightCache.apply (ver arriba).
alias antilag_dnc_original_pbDayNightTint pbDayNightTint

def pbDayNightTint(object)
  if ($antilag_dnc_current_weather) ||
     (object.is_a?(Sprite_Character) && object.instance_variable_get(:@antilag_dnc_active))
    DayNightCache.apply(object)
  else
    antilag_dnc_original_pbDayNightTint(object)
  end
end


#===============================================================================
# PARCHE: Sprite_Character#update
#===============================================================================
class Sprite_Character < RPG::Sprite
  alias antilag_dnc_sc_update update
  def update
    @antilag_dnc_active = true
    antilag_dnc_sc_update
  ensure
    @antilag_dnc_active = false
  end
end


#===============================================================================
# PARCHE: RPG::Weather#update
#===============================================================================
module RPG
  class Weather
    alias antilag_dnc_weather_update update
    def update
      $antilag_dnc_current_weather = true
      antilag_dnc_weather_update
    ensure
      $antilag_dnc_current_weather = false
    end
  end
end


#===============================================================================
# PARCHE: invalidacion de cache
#===============================================================================

# Cuando cambia el tono global de pantalla (dia/noche forzado, eventos, etc.)
class Spriteset_Map
  alias antilag_dnc_sm_update update
  def update
    cur = $game_screen.tone
    if !@_al_dnc_prev_tone ||
       @_al_dnc_prev_tone.red   != cur.red   ||
       @_al_dnc_prev_tone.green != cur.green ||
       @_al_dnc_prev_tone.blue  != cur.blue  ||
       @_al_dnc_prev_tone.gray  != cur.gray
      DayNightCache.invalidate
      @_al_dnc_prev_tone = Tone.new(cur.red, cur.green, cur.blue, cur.gray)
    end
    antilag_dnc_sm_update
  end
end

# Cuando se cambia de mapa (outdoor/indoor puede alterar el resultado del tono)
class Game_Map
  alias antilag_dnc_gm_setup setup
  def setup(map_id)
    antilag_dnc_gm_setup(map_id)
    DayNightCache.invalidate
  end
end