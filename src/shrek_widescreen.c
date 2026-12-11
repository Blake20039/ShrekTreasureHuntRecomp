/*
 * Shrek Treasure Hunt widescreen / ultrawide.
 *
 * Backs the "shrek.enhancement.widescreen" package. The swamp and the ten
 * minigames are 3D scenes projected through the GTE, so the runtime's GTE
 * game mode (game.toml [widescreen] gte_game_mode) renders every frame that
 * projects vertices native-wide and keeps the rest (logos, STR movies, the
 * loading screens and the pre-rendered menus) at 4:3. This plugin only picks
 * the display aspect the player chose; the projection, HUD placement and
 * presentation are the framework's.
 *
 * Netplay clears title mods, so matches keep the console's 4:3.
 */
#include "mod_plugins.h"

#include <string.h>

#define SHREK_WS_PACKAGE "shrek.enhancement.widescreen"
#define SHREK_WS_FEATURE "widescreen"

static void shrek_widescreen_activate(void) {
    char aspect[16] = "";
    if (!psx_mod_option_value(SHREK_WS_PACKAGE, SHREK_WS_FEATURE, "aspect",
                              aspect, sizeof aspect) || !aspect[0])
        strcpy(aspect, "21:9");

    if (strcmp(aspect, "fit") == 0) {
        /* Open at 16:9, then follow every resize with no upper limit. */
        (void)psx_mod_set_fixed_display_aspect(16, 9);
        (void)psx_mod_set_adaptive_display_aspect(0, 0);
    } else if (strcmp(aspect, "16:9") == 0) {
        (void)psx_mod_set_fixed_display_aspect(16, 9);
    } else if (strcmp(aspect, "32:9") == 0) {
        (void)psx_mod_set_fixed_display_aspect(32, 9);
    } else {
        /* 21:9 and any unknown value; 64:27 panels are close enough for the
         * present scaling to absorb. */
        (void)psx_mod_set_fixed_display_aspect(21, 9);
    }
}

PSX_MOD_CONSTRUCTOR(shrek_register_widescreen_plugin) {
    (void)psx_mod_register_activation_plugin("shrek.widescreen",
                                             shrek_widescreen_activate);
}
