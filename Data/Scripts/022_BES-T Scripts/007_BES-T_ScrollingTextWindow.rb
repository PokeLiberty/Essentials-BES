#===============================================================================
# Permite scrollear textos largos en los textos de Window_UnformattedTextPokemon
# Usado para la descripción de los items en la bolsa y tienda.
# 
# Creado por razejin para sus parches de traducción, 
# incluido en BES para mayor facilidad para todos en el futuro.
# Visitad su discord https://discord.gg/JhCgqxfZNB
#===============================================================================
if defined?(Window_UnformattedTextPokemon)
    class ScrollingTextWindow < Window_UnformattedTextPokemon
      SCROLL_START_WAIT = 45
      SCROLL_END_WAIT   = 60
  
      def initialize(text="")
        @awn_text_h = 0
        @awn_phase  = 0
        @awn_wait   = 0
        @awn_tick   = 0
        super(text)
      end
  
      # Altura realmente visible: el marco menos los bordes, limitado por la pantalla
      def awn_visible_h
        h = [self.height - self.borderY, 1].max
        screen_h = Graphics.height - self.y - 16
        h = [h, screen_h].min if screen_h > 0
        return h
      end
  
      def awn_reset_scroll
        @awn_phase = 0
        @awn_wait  = 0
        @awn_tick  = 0
        self.oy = 0
      end
  
      def text=(value)
        @text = value || ""
        awn_reset_scroll
        refresh
      end
  
      def refresh
        cw    = [self.width - self.borderX, 1].max
        dims  = resizeToFitInternal(@text, self.width)
        @awn_text_h = dims[1]
        vis_h = awn_visible_h
        self.contents = pbDoEnsureBitmap(self.contents, cw, [dims[1], vis_h].max)
        self.contents.clear
        drawTextEx(self.contents, 0, 0, cw, 0, @text.gsub(/\r/, ""), @baseColor, @shadowColor)
      end
  
      def update
        super
        max_oy = [@awn_text_h - awn_visible_h, 0].max
        if max_oy <= 0
          self.oy = 0 if self.oy != 0
          return
        end
        @awn_tick += 1
        case @awn_phase
        when 0
          @awn_wait += 1
          if @awn_wait >= SCROLL_START_WAIT
            @awn_wait = 0; @awn_phase = 1
          end
        when 1
          if @awn_tick.even?
            self.oy = [self.oy + 1, max_oy].min
            if self.oy >= max_oy
              @awn_phase = 2; @awn_wait = 0
            end
          end
        when 2
          @awn_wait += 1
          if @awn_wait >= SCROLL_END_WAIT
            @awn_wait = 0; @awn_phase = 3
          end
        when 3
          if @awn_tick.even?
            self.oy = [self.oy - 1, 0].max
            if self.oy <= 0
              @awn_phase = 0; @awn_wait = 0
            end
          end
        end
      end
    end
end  
