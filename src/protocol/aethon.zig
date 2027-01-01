// SPDX-License-Identifier: AGPL-3.0-only
//! Aethon semantic protocol schema for Pyrois (cross-version stable).
//!
//! Wire field numbers, XOR masks, and CmdIDs live in `versions/<ver>_desc.zig`
//! and are selected at compile time through `desc.zig`. Cross-version stable
//! packet headers and save schema 1 definitions live in `aethon_stable.zig`.
const std = @import("std");
pub const KeyValue = @import("protobuf.zig").KeyValue;

// ============================================================================
// Wire Enums (non-exhaustive enum(i32) tolerating client additions)
// ============================================================================

pub const ActionType = enum(i32) {
    none = 0,
    wait_seconds = 1,
    log_text = 2,
    wait = 3,
    log = 4,
    open_ui = 5,
    switch_section = 6,
    anim_ctrler_param = 7,
    show_tip = 8,
    show_pop_window = 9,
    walk_far_away = 10,
    open_dialog_hollow = 12,
    close_dialog_hollow = 13,
    play_anim_hollow = 14,
    camera_stretch = 15,
    camera_move = 16,
    camera_move_v2 = 17,
    show_tip_hollow = 18,
    show_pop_window_hollow = 19,
    play_post_effect = 20,
    enter_hollow_quest = 21,
    enter_archive_file_quest = 22,
    preset = 23,
    black_mask = 24,
    play_sound = 25,
    close_tip = 26,
    reconect_chessboard = 27,
    hollow_set_switch_effect = 28,
    out_door = 29,
    freeze_chessboard_camera = 30,
    show_vhs_store_level_tips = 31,
    interact_npc_with_anim = 32,
    change_hollow_bg = 33,
    trash_gacha_get_data = 34,
    trash_gacha = 35,
    show_quest_tip = 36,
    teleport_ui = 37,
    camera_active = 38,
    camera_reset = 39,
    create_fc = 40,
    behaviour_fc = 41,
    send_event_fc = 42,
    read_fc_black_board_data = 43,
    write_fc_black_board_data = 44,
    change_sound_state = 45,
    afk_hollow = 46,
    switch_big_tv = 49,
    trigger_interact = 52,
    stop_anim = 53,
    get_trust = 54,
    play_dialog_anim = 56,
    unfreeze_chessboard_camera = 57,
    wait_tips_end = 58,
    begin_tutorial_guide = 59,
    focus_camera = 60,
    unlock_clue = 61,
    avatar_tips_switch = 62,
    finish_rescue = 63,
    play_tv_effect = 64,
    set_interact_point = 65,
    hide_main_city_ui = 66,
    chat_camera = 67,
    create_client_entity = 68,
    set_npc_visible_client = 69,
    gacha_item_perform = 70,
    set_message_client = 71,
    mod_main_city_time_client = 72,
    modify_light_level_perform = 73,
    set_position = 74,
    set_chessboard_perform_mode = 75,
    transition = 76,
    wait_until_ui_close = 77,
    wait_transition_end = 78,
    close_ui = 79,
    quit_photo = 80,
    show_teleport_ui = 81,
    modify_camera_target_section = 82,
    camera_back_to_player = 83,
    reset_scene_obj = 84,
    manual_accelerate = 85,
    break_navigate = 86,
    show_exit_button_new = 88,
    show_bottom_tip_hollow = 89,
    show_chapter_tip = 90,
    enter_dungeon_quest = 91,
    download_full_resource = 92,
    area_tips = 93,
    client_perform = 94,
    show_item = 95,
    switch_ova = 96,
    set_lift_status = 97,
    area_camera_modify = 98,
    trigger_perform_behavior = 99,
    switch_atmosphere = 100,
    modify_light_diffusion_points = 101,
    mod_cat_name = 102,
    open_ui_game = 103,
    open_dialog_hollow_v2 = 104,
    play_dialog_anim_v2 = 105,
    close_dialog_hollow_v2 = 106,
    break_dialog_anim_v2 = 107,
    wait_anim_end = 108,
    play_anim_sequence = 109,
    end_overlordfeast_game = 110,
    play_aim_sequence = 111,
    client_switch_delay = 112,
    begin_photo = 113,
    chessboard_game_henshin = 114,
    switch_guise_avatar = 115,
    enter_big_scene = 116,
    switch_control_avatar_tips = 117,
    begin_general_level = 118,
    temp_unlock_tip = 119,
    client_screen_effect = 120,
    play_sound_directly = 121,
    begin_big_scene_dungeon = 122,
    @"if" = 1001,
    start_loop = 1002,
    end_loop = 1003,
    call_function = 1004,
    @"return" = 1005,
    reset_event = 1006,
    add_item = 1007,
    set_variable = 1008,
    set_condition_progress = 1009,
    random_variable_value = 1010,
    list_special_opt = 1011,
    finish_quest = 1012,
    random_with_weight = 1013,
    perform = 1014,
    reward = 1015,
    set_list = 1016,
    get_list = 1017,
    start_action = 1018,
    set_string = 1019,
    send_custom_event_tracking = 1020,
    empty_action = 1021,
    set_vector2 = 1022,
    @"switch" = 1023,
    switch_compare_int = 1024,
    draw = 1025,
    set_vec2_list = 1026,
    get_vec2_list = 1027,
    call_function_v2 = 1028,
    chat_plus_perform = 1029,
    enter_hollow_shop = 2001,
    make_choice = 2002,
    modify_scene_property = 2003,
    finish_event = 2004,
    trigger_battle = 2005,
    average_avatar_hp = 2006,
    remove_card = 2007,
    drop_pool = 2009,
    transfer = 2011,
    finish_hollow = 2012,
    random_item_card = 2014,
    event_modification = 2015,
    change_avatar_state = 2016,
    drop_pack = 2017,
    set_map_state = 2018,
    drop_curse = 2019,
    log_hollow = 2020,
    drop_card = 2021,
    change_hollow_event_weight = 2022,
    remove_curse = 2023,
    hide_node = 2024,
    set_challenge = 2025,
    drop_challenge_id = 2026,
    get_avatar_info = 2027,
    set_hollow_item = 2028,
    change_character = 2029,
    new_hollow = 2030,
    slot_machine = 2033,
    set_hollow_black_out = 2034,
    finish_black_out = 2035,
    set_hollow_system_state = 2036,
    add_character = 2037,
    lock_curse = 2038,
    hollow_distance = 2039,
    push_back = 2040,
    apply_ability = 2041,
    remove_ability = 2042,
    random_battle_id = 2044,
    get_index_by_filter = 2046,
    set_battle_type = 2048,
    get_position = 2049,
    start_mini_game = 2050,
    set_hollow_item_slot = 2051,
    get_hollow_item = 2052,
    search_grid = 2053,
    set_npc_state = 2054,
    get_npc_instance_id = 2055,
    destory_npc = 2056,
    add_character_abyss = 2057,
    change_character_abyss = 2058,
    get_character_pool_abyss = 2059,
    abyss_drop_character_pool = 2060,
    get_leader_of_hollow_npc = 2061,
    set_leader_of_hollow_npc = 2062,
    update_save_npc_num = 2063,
    push_with_direction = 2064,
    hollow_npc_find_path = 2065,
    hollow_npc_move = 2066,
    new_chessboard = 2067,
    go_to_next_layer = 2068,
    go_to_chessboard = 2069,
    get_pre_chessboard = 2070,
    trigger_hollow_npc_behavior = 2071,
    show_layer_result = 2072,
    henshin = 2073,
    create_hollow_npc = 2074,
    drop_chessboard_id = 2075,
    make_dialog_choice = 2076,
    get_event_id = 2077,
    count_drop_pool = 2078,
    make_item_choice = 2079,
    hp_act_hollow = 2080,
    ban_hollow_event = 2081,
    coordinate_transform = 2082,
    register_variable_condition = 2083,
    on_off_category = 2084,
    reset_big_tv_snapshot = 2087,
    big_tv_support_snapshot = 2088,
    set_event_icon = 2089,
    get_anim_sheet_id = 2090,
    hollow_npc_henshin = 2091,
    hollow_npc_transfer = 2092,
    bind_big_tv = 2093,
    move_npc_to_section = 2098,
    get_npc_id = 2099,
    search_hollow_npc = 2100,
    boom = 2101,
    trigger_hollow_event = 2102,
    break_dialog_anim = 2103,
    move_big_tv = 2104,
    set_next_layer_chessboard_id = 2105,
    get_boss_battle_event = 2106,
    create_hollow_snake = 2107,
    set_grid_stamina_state = 2108,
    display_big_tv_chessboard = 2109,
    split_hollow_snake = 2110,
    get_hollow_snake_info = 2111,
    modify_hollow_snake = 2112,
    change_hollow_npc_apperance = 2113,
    open_big_tv_sokoban_game = 2114,
    set_interconnected_story_event = 2115,
    hollow_npc_imitate = 2116,
    trigger_hollow_npc_early_act = 2117,
    get_avatar_by_tag = 2118,
    set_battle_type_abyss = 2119,
    remove_event_id_from_random_pool = 2120,
    recycle_hollow_item = 2121,
    copy_event = 2122,
    ban_character = 2123,
    remove_character = 2124,
    set_npc_attr = 2125,
    get_npc_attr = 2126,
    hit_npc = 2127,
    get_player_hollow_move_path = 2128,
    get_big_tv_index = 2129,
    clear_npc = 2130,
    save_mini_snapshot = 2131,
    get_possess_hollow_item = 2132,
    reset_hollow_line_quest = 2133,
    modify_light_level = 2134,
    get_light_level = 2135,
    add_hollow_light = 2136,
    remove_hollow_light = 2137,
    modify_chessboard_plugin = 2138,
    get_light_uid = 2139,
    new_boom = 2140,
    set_entity_param = 2141,
    get_entity_param = 2142,
    repair_zone = 2143,
    push_repair_zone = 2144,
    set_inner_world_map_state = 2145,
    list_convert = 2146,
    abyss_get_battle_event = 2147,
    trigger_entity_basic_behavior = 2148,
    trigger_entity_move = 2149,
    trigger_entity_transfer = 2150,
    trigger_entity_interact = 2151,
    upgrade_card = 2152,
    new_time_rewind = 2153,
    enter_time_rewind = 2154,
    init_time_segment = 2155,
    modify_time_segment = 2156,
    modify_time_rewind = 2157,
    get_time_rewind_info = 2158,
    finish_key_segment = 2159,
    activate_grid_in_segment = 2160,
    count_card_pool = 2161,
    make_bangboo_choice = 2162,
    change_bangboo_choice = 2163,
    trigger_entity_script = 2164,
    add_stress_punish_curse = 2165,
    popup_tip = 2166,
    hide_hollow_entity = 2167,
    get_entity_priority_list = 2168,
    chess_ui_controller = 2169,
    get_entity_priority = 2170,
    create_entity = 2171,
    destroy_entity_by_uid = 2172,
    interact_with_entity = 2173,
    search_position = 2174,
    filter_hollow_entity = 2175,
    modify_stacking_order = 2176,
    init_conway_life_game = 2177,
    iterate_conway_life_game = 2178,
    change_conway_life_game_grid_state = 2179,
    big_tv_chess_ui_controller = 2180,
    set_entity_state = 2181,
    remove_entity_state = 2182,
    get_event_texture = 2183,
    modify_component = 2184,
    change_hollow_sound_state = 2185,
    set_entity_script_variable = 2186,
    create_signal = 2187,
    subscribe_signal = 2188,
    unk_2189 = 2189,
    send_signal = 2190,
    destroy_signal = 2191,
    set_multi_hollow_out_section = 2192,
    get_entity_script_variable = 2193,
    remove_chessboard = 2194,
    begin_tutorial_guide_interact = 2195,
    time_rewind_interact = 2196,
    limbo_avatar_card = 2197,
    limbo_camp_event = 2198,
    modify_aim_rect_component = 2199,
    remove_from_pool = 2200,
    activate_segment_interact = 2201,
    record_use_initiative_item = 2202,
    modify_multi_hollow_out_floor = 2203,
    set_multi_hollow_out_view = 2204,
    mark_grid_as_elevator = 2205,
    move_elevator_to_section = 2206,
    next_drop_clue_event = 2207,
    move_hollow_event = 2208,
    get_focus_camera_param = 2209,
    replace_card = 2210,
    load_event_param = 2211,
    set_layer_type = 2212,
    create_hollow_spawner = 2213,
    set_hollow_spawner = 2214,
    get_hollow_spawner = 2215,
    run_hollow_spawner = 2216,
    play_hollow_qte_game = 2217,
    set_hollow_play_ui = 2218,
    set_hollow_activity_param = 2219,
    get_hollow_activity_param = 2220,
    reward_with_perform = 2221,
    init_hacker_game = 2222,
    modify_hacker_game_param = 2223,
    modify_pop_interact_component = 2224,
    set_level_global_variable = 2225,
    event_modification_by_falling = 2226,
    try_move_elevator = 2227,
    get_event_pool_event = 2228,
    chess_ui_3_d_controller = 2229,
    hollow_game_finish_to_level = 2230,
    chessboard_sokoban_ui_info = 2231,
    create_npc = 3001,
    set_quest_phase = 3002,
    change_interact = 3003,
    interact_finish = 3004,
    remove_main_city_quest_npc = 3005,
    remove_main_city_quest_interact = 3006,
    change_back_scene_info = 3007,
    reset_main_city_quest_group = 3008,
    unlock_hollow_quest = 3010,
    set_npc_visible = 3011,
    remove_interact = 3012,
    remove_npc = 3013,
    set_vhs_store_level = 3014,
    set_vhs_store_trend_state = 3015,
    switch_main_city_time = 3016,
    the_world = 3017,
    force_refresh = 3018,
    forbid_afk = 3019,
    switch_main_character = 3020,
    set_land_event_finish = 3021,
    set_bgm = 3022,
    set_main_city_object_state = 3023,
    event_choice = 3024,
    create_move_npc = 3025,
    change_guide_point = 3026,
    add_daily_quest = 3027,
    add_micro_task = 3028,
    set_first_meet = 3029,
    create_camera_zone = 3030,
    set_main_city_time = 3031,
    next_main_city_time_period = 3032,
    player_switch_main_character = 3033,
    end_transition = 3034,
    add_vhs_flow_buff = 3035,
    activate_photo_id = 3036,
    accelerate_main_city_time = 3037,
    set_trash_new_flag = 3038,
    use_last_time = 3039,
    occupy_overnight = 3040,
    show_photo_quest_finish_tip = 3041,
    add_sound_amb = 3042,
    submit_item = 3043,
    mod_trust = 3044,
    set_partner_event_state = 3045,
    send_message = 3046,
    switch_track_quest = 3047,
    mod_npc = 3048,
    accept_overnight = 3049,
    active_trigger = 3050,
    mod_obj_state = 3051,
    mod_scene_obj = 3052,
    fans_settle = 3053,
    open_hall_game = 3054,
    add_partner_event = 3055,
    exec_overnight_event = 3056,
    sofa_rest_next_time_period = 3057,
    begin_ui_game = 3058,
    prepare_data = 3059,
    clear_rp_recommend_result = 3060,
    do_main_city_game = 3061,
    show_in_todo = 3062,
    change_npc_name = 3063,
    create_ova = 3064,
    set_ova_state = 3065,
    switch_main_character_guise = 3066,
    complete_hall_game = 3068,
    hide_main_control_avatar = 3069,
    eat_ramen = 3070,
    ongoing_tips = 3071,
    set_sound = 3072,
    gen_camp_idle_dynamic_text_item = 3073,
    exec_attractor = 3074,
    enable_attractor = 3075,
    drink_cafe = 3076,
    switch_control_role_skin_id = 3077,
    stop_quest = 3078,
    set_control_role_accessory = 3079,
    add_elpis_revival_fish = 3080,
    finish_aquarium_auto_fishing = 3081,
    reset_avatar_lock_state = 3082,
    add_aquarium_fish = 3083,
    gen_msg_bottle_dynamic_text_item = 3084,
    get_attractor_state = 3085,
    set_main_city_npc_state = 3086,
    set_main_city_weather = 3087,
    play_bubble_group = 3088,
    wait_store_close = 3089,
    notify_npc = 3090,
    lucky_money = 3091,
    show_story_special_pop_window = 3092,
    show_inter_knot_post = 3093,
    client_check_resource = 3094,
    bangkov_item_submit = 3095,
    new_submit_item = 3096,
    map_choose_by_event = 4001,
    map_choose_by_layer = 4002,
    map_choose_by_num = 4003,
    map_choose_by_range = 4004,
    map_clear_pool = 4005,
    map_set_event = 4007,
    map_set_layer = 4008,
    map_set_tag = 4009,
    _,
};

pub const AvatarShowWeaponType = enum(i32) {
    locked = 0,
    show = 1,
    hide = 2,
    _,
};

pub const BuddyUnitType = enum(i32) {
    none = 0,
    unk_1 = 1,
    fighting = 2,
    assisting = 3,
    _,
};

pub const EntranceState = enum(i32) {
    unk_0 = 0,
    unk_1 = 1,
    unk_2 = 2,
    unk_3 = 3,
    unk_4 = 4,
    _,
};

pub const EntranceType = enum(i32) {
    none = 0,
    constant = 1,
    scheduled = 2,
    _,
};

pub const InteractTarget = enum(i32) {
    unk_0 = 0,
    unk_1 = 1,
    npc = 2,
    _,
};

pub const LayerStatus = enum(i32) {
    unk_0 = 0,
    unk_1 = 1,
    unk_2 = 2,
    unk_4 = 4,
    unk_8 = 8,
    _,
};

pub const ModAvatarType = enum(i32) {
    unk_0 = 0,
    unk_1 = 1,
    unk_2 = 2,
    _,
};

pub const PlayerKickReason = enum(i32) {
    unk_0 = 0,
    unk_1 = 1,
    unk_2 = 2,
    server_close = 3,
    unk_4 = 4,
    unk_5 = 5,
    unk_6 = 6,
    unk_7 = 7,
    unk_8 = 8,
    unk_9 = 9,
    unk_10 = 10,
    unk_11 = 11,
    _,
};

pub const QuestState = enum(i32) {
    unk_0 = 0,
    unk_1 = 1,
    unk_2 = 2,
    unk_3 = 3,
    unk_4 = 4,
    _,
};

pub const Retcode = enum(i32) {
    succ = 0,
    invalid_request_data = 22,
    quest_not_found = 1400,
    avatar_param_error = 1408,
    avatar_invalid_dress_index = 1459,
    avatar_dress_index_not_equipped = 1460,
    avatar_no_weapon = 1462,
    item_not_found = 1505,
    scene_not_found = 1800,
    scene_not_right = 1801,
    dungeon_not_found = 1802,
    dungeon_no_retry = 1803,
    forbid_mod_time = 1822,
    _,

    pub fn int(self: Retcode) i32 {
        return @backingInt(self);
    }
};

// ============================================================================
// 1. 登录、握手与会话 (Login, Handshake & Session)
// ============================================================================

pub const DummyScRsp = struct {
    pub const pb_desc_name = "DummyScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetAuthkeyCsReq = struct {
    pub const pb_desc_name = "GetAuthkeyCsReq";

    pub const init: @This() = .{};
};

pub const GetSelfBasicInfoCsReq = struct {
    pub const pb_desc_name = "GetSelfBasicInfoCsReq";

    pub const init: @This() = .{};
};

pub const GetSelfBasicInfoScRsp = struct {
    pub const pb_desc_name = "GetSelfBasicInfoScRsp";
    retcode: i32 = 0,
    self_basic_info: ?SelfBasicInfo = null,

    pub const init: @This() = .{};
};

pub const GetServerTimestampCsReq = struct {
    pub const pb_desc_name = "GetServerTimestampCsReq";

    pub const init: @This() = .{};
};

pub const GetServerTimestampScRsp = struct {
    pub const pb_desc_name = "GetServerTimestampScRsp";
    retcode: i32 = 0,
    utc_offset: i32 = 0,
    timestamp: u64 = 0,

    pub const init: @This() = .{};
};

pub const KeepAliveNotify = struct {
    pub const pb_desc_name = "KeepAliveNotify";
    data: []const u8 = "",

    pub const init: @This() = .{};
};

// Cross-version stable wire struct (target: aethon_stable.zig)

pub const PlayerGetTokenCsReq = struct {
    pub const pb_desc_name = "PlayerGetTokenCsReq";
    client_rand_key: []const u8 = "",
    account_uid: []const u8 = "",
    rsa_ver: u32 = 0,
    token: []const u8 = "",
    uid: u32 = 0,
    device: []const u8 = "",

    pub const init: @This() = .{};
};

pub const PlayerGetTokenScRsp = struct {
    pub const pb_desc_name = "PlayerGetTokenScRsp";
    uid: u32 = 0,
    blacklist_reason: u32 = 0,
    retcode: i32 = 0,
    server_rand_key: []const u8 = "",
    blacklist_end_timestamp: i64 = 0,
    sign: []const u8 = "",

    pub const init: @This() = .{};
};

pub const PlayerKickScNotify = struct {
    pub const pb_desc_name = "PlayerKickScNotify";
    reason: ?PlayerKickReason = null,

    pub const init: @This() = .{};
};

pub const PlayerLoginCsReq = struct {
    pub const pb_desc_name = "PlayerLoginCsReq";

    pub const init: @This() = .{};
};

pub const PlayerLoginScRsp = struct {
    pub const pb_desc_name = "PlayerLoginScRsp";

    pub const init: @This() = .{};
};

pub const PlayerLogoutCsNotify = struct {
    pub const pb_desc_name = "PlayerLogoutCsNotify";

    pub const init: @This() = .{};
};

pub const PlayerSyncScNotify = struct {
    pub const pb_desc_name = "PlayerSyncScNotify";
    avatar: ?AvatarSync = null,
    item: ?ItemSync = null,
    self_basic_info: ?SelfBasicInfo = null,
    buddy: ?BuddySync = null,
    misc: ?MiscSync = null,
    big_scene: ?BigSceneSync = null,
    hadal_zone: ?HadalZoneSync = null,

    pub const init: @This() = .{};
};

pub const SelfBasicInfo = struct {
    pub const pb_desc_name = "SelfBasicInfo";
    avatar_id: u32 = 0,
    control_avatar_id: u32 = 0,
    level: u32 = 0,
    name_change_times: u32 = 0,
    world_level: u32 = 0,
    exp: u32 = 0,
    role_create_time: i64 = 0,
    nick_name: []const u8 = "",
    control_guise_avatar_id: u32 = 0,
    combat_avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

// ============================================================================
// 2. 主城与交互 (Main City & Interaction)
// ============================================================================

pub const ActionInfo = struct {
    pub const pb_desc_name = "ActionInfo";
    action_type: ?ActionType = null,
    body: []const u8 = "",

    pub const init: @This() = .{};
};

// Cross-version stable wire struct (target: aethon_stable.zig)

pub const ActionShowTeleportUi = struct {
    pub const pb_desc_name = "ActionShowTeleportUi";
    black_mask: bool = false,

    pub const init: @This() = .{};
};

// Cross-version stable wire struct (target: aethon_stable.zig)

pub const AreaGroupInfo = struct {
    pub const pb_desc_name = "AreaGroupInfo";
    area_progress: u32 = 0,
    is_unlocked: bool = false,
    group_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const AreaMapData = struct {
    pub const pb_desc_name = "AreaMapData";
    street: std.ArrayList(AreaStreetInfo) = .empty,
    group: std.ArrayList(AreaGroupInfo) = .empty,

    pub const init: @This() = .{};
};

pub const AreaStreetInfo = struct {
    pub const pb_desc_name = "AreaStreetInfo";
    is_area_pop_show: bool = false,
    is_urban_area_show: bool = false,
    is_unlocked: bool = false,
    area_progress: u32 = 0,
    is_3d_area_show: bool = false,
    area_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const ConfigShowTip = struct {
    pub const pb_desc_name = "ConfigShowTip";
    tip_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const EnterSceneScNotify = struct {
    pub const pb_desc_name = "EnterSceneScNotify";
    scene: ?SceneData = null,
    dungeon: ?DungeonInfo = null,

    pub const init: @This() = .{};
};

pub const EnterSectionCompleteCsReq = struct {
    pub const pb_desc_name = "EnterSectionCompleteCsReq";

    pub const init: @This() = .{};
};

pub const EnterSectionCompleteScRsp = struct {
    pub const pb_desc_name = "EnterSectionCompleteScRsp";

    pub const init: @This() = .{};
};

pub const EnterSectionCsReq = struct {
    pub const pb_desc_name = "EnterSectionCsReq";
    section_id: u32 = 0,
    transform_id: []const u8 = "",
    reason: u32 = 0,
    position: ?Transform = null,
    tag: u32 = 0,

    pub const init: @This() = .{};
};

pub const EnterWorldCsReq = struct {
    pub const pb_desc_name = "EnterWorldCsReq";

    pub const init: @This() = .{};
};

pub const EnterWorldScRsp = struct {
    pub const pb_desc_name = "EnterWorldScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetAreaMapDataCsReq = struct {
    pub const pb_desc_name = "GetAreaMapDataCsReq";

    pub const init: @This() = .{};
};

pub const GetAreaMapDataScRsp = struct {
    pub const pb_desc_name = "GetAreaMapDataScRsp";
    retcode: i32 = 0,
    data: ?AreaMapData = null,

    pub const init: @This() = .{};
};

pub const GetNewAreaPortalListCsReq = struct {
    pub const pb_desc_name = "GetNewAreaPortalListCsReq";

    pub const init: @This() = .{};
};

pub const GetNewAreaPortalListScRsp = struct {
    pub const pb_desc_name = "GetNewAreaPortalListScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const HallRefreshScNotify = struct {
    pub const pb_desc_name = "HallRefreshScNotify";
    force_refresh: bool = false,
    control_avatar_id: u32 = 0,
    section_id: u32 = 0,
    npc_list: std.ArrayList(NpcInfo) = .empty,
    control_guise_avatar_id: u32 = 0,
    day_of_week: u32 = 0,
    scene_time_in_minutes: u32 = 0,

    pub const init: @This() = .{};
};

pub const HallSceneData = struct {
    pub const pb_desc_name = "HallSceneData";
    section_id: u32 = 0,
    npc_list: std.ArrayList(NpcInfo) = .empty,
    position: ?Transform = null,
    scene_time_in_minutes: u32 = 0,
    control_guise_avatar_id: u32 = 0,
    control_avatar_id: u32 = 0,
    day_of_week: u32 = 0,
    transform_id: []const u8 = "",

    pub const init: @This() = .{};
};

pub const InteractInfo = struct {
    pub const pb_desc_name = "InteractInfo";
    scale_x: f64 = 0,
    interact_target_list: std.ArrayList(InteractTarget) = .empty,
    scale_y: f64 = 0,
    name: []const u8 = "",
    scale_z: f64 = 0,
    scale_w: f64 = 0,
    tag_id: i32 = 0,
    scale_r: f64 = 0,

    pub const init: @This() = .{};
};

pub const InteractWithUnitCsReq = struct {
    pub const pb_desc_name = "InteractWithUnitCsReq";
    type: ?InteractTarget = null,
    interact_id: i32 = 0,

    pub const init: @This() = .{};
};

pub const LeaveCurSceneCsReq = struct {
    pub const pb_desc_name = "LeaveCurSceneCsReq";

    pub const init: @This() = .{};
};

pub const ModMainCityTimeCsReq = struct {
    pub const pb_desc_name = "ModMainCityTimeCsReq";
    time_period: u32 = 0,

    pub const init: @This() = .{};
};

pub const NpcInfo = struct {
    pub const pb_desc_name = "NpcInfo";
    is_active: bool = false,
    npc_id: u32 = 0,
    interacts_info: std.ArrayList(KeyValue(u32, ?InteractInfo)) = .empty,

    pub const init: @This() = .{};
};

pub const SavePosInMainCityCsReq = struct {
    pub const pb_desc_name = "SavePosInMainCityCsReq";
    real_save: bool = false,
    position: ?Transform = null,
    section_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const SceneData = struct {
    pub const pb_desc_name = "SceneData";
    fight_scene_data: ?FightSceneData = null,
    hadal_zone_scene_data: ?HadalZoneSceneData = null,
    play_type: u32 = 0,
    enemy_property_scale: u32 = 0,
    scene_type: u32 = 0,
    scene_id: u32 = 0,
    hall_scene_data: ?HallSceneData = null,

    pub const init: @This() = .{};
};

pub const ScenePerformInfo = struct {
    pub const pb_desc_name = "ScenePerformInfo";
    time: []const u8 = "",

    pub const init: @This() = .{};
};

pub const SceneRewardInfo = struct {
    pub const pb_desc_name = "SceneRewardInfo";

    pub const init: @This() = .{};
};

pub const SectionEventScNotify = struct {
    pub const pb_desc_name = "SectionEventScNotify";
    tag: u32 = 0,
    section_id: u32 = 0,
    action_list: std.ArrayList(ActionInfo) = .empty,

    pub const init: @This() = .{};
};

pub const SectionRefreshCsReq = struct {
    pub const pb_desc_name = "SectionRefreshCsReq";

    pub const init: @This() = .{};
};

pub const SectionRefreshScRsp = struct {
    pub const pb_desc_name = "SectionRefreshScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const TeleportUnlockInfo = struct {
    pub const pb_desc_name = "TeleportUnlockInfo";
    unlocked_list: std.ArrayList(i32) = .empty,

    pub const init: @This() = .{};
};

pub const Transform = struct {
    pub const pb_desc_name = "Transform";
    position: std.ArrayList(f64) = .empty,
    rotation: std.ArrayList(f64) = .empty,

    pub const init: @This() = .{};
};

pub const UrbanAreaShowCsReq = struct {
    pub const pb_desc_name = "UrbanAreaShowCsReq";

    pub const init: @This() = .{};
};

pub const UrbanAreaShowInfo = struct {
    pub const pb_desc_name = "UrbanAreaShowInfo";
    is_3d_area_show: bool = false,
    is_area_pop_show: bool = false,
    area_id: u32 = 0,
    is_urban_area_show: bool = false,

    pub const init: @This() = .{};
};

// ============================================================================
// 3. 大世界与楼层 (Big Scene & Floors)
// ============================================================================

pub const ActiveRollbackPointCsReq = struct {
    pub const pb_desc_name = "ActiveRollbackPointCsReq";
    group_id: u32 = 0,
    point_name: []const u8 = "",
    rollback_point: ?RollbackPointInfo = null,

    pub const init: @This() = .{};
};

pub const BigSceneAvatarInfo = struct {
    pub const pb_desc_name = "BigSceneAvatarInfo";
    avatar_id: u32 = 0,
    source: i32 = 0,
    cur_state: i32 = 0,
    cur_hp: u32 = 0,
    operation: i32 = 0,
    unit: ?AvatarUnitInfo = null,

    pub const init: @This() = .{};
};

pub const BigSceneBuddyInfo = struct {
    pub const pb_desc_name = "BigSceneBuddyInfo";
    buddy_id: u32 = 0,
    source: i32 = 0,
    operation: i32 = 0,
    unit: ?BuddyUnitInfo = null,

    pub const init: @This() = .{};
};

pub const BigSceneSync = struct {
    pub const pb_desc_name = "BigSceneSync";
    scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    cur_scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    cur_buddy: ?BigSceneBuddyInfo = null,
    is_team_replaced: bool = false,

    pub const init: @This() = .{};
};

pub const BigSceneTeamData = struct {
    pub const pb_desc_name = "BigSceneTeamData";
    cur_buddy: ?BigSceneBuddyInfo = null,
    scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    cur_scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,

    pub const init: @This() = .{};
};

pub const BigSceneTeamReplaceCsReq = struct {
    pub const pb_desc_name = "BigSceneTeamReplaceCsReq";
    new_team_avatar_id_list: std.ArrayList(u32) = .empty,
    buddy_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const EnterFloorCsReq = struct {
    pub const pb_desc_name = "EnterFloorCsReq";
    rollback_point: ?RollbackPointInfo = null,
    floor_id: u32 = 0,
    floor_md5: []const u8 = "",

    pub const init: @This() = .{};
};

pub const EnterFloorDoneCsReq = struct {
    pub const pb_desc_name = "EnterFloorDoneCsReq";
    floor_md5: []const u8 = "",
    floor_version: u32 = 0,

    pub const init: @This() = .{};
};

pub const EnterFloorScNotify = struct {
    pub const pb_desc_name = "EnterFloorScNotify";
    floor_id: u32 = 0,
    time_in_minutes: u32 = 0,
    floor_position: ?FloorPositionInfo = null,
    day_of_week: u32 = 0,
    rollback_point: ?RollbackPointInfo = null,
    control_entity: ?SceneEntityInfo = null,
    scene_id: u32 = 0,
    pos: ?Vector3 = null,
    big_scene_team: ?BigSceneTeamData = null,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonFloorInfo = struct {
    pub const pb_desc_name = "BigSceneDungeonFloorInfo";
    floor_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonHadalInfo = struct {
    pub const pb_desc_name = "BigSceneDungeonHadalInfo";
    layer_index: u32 = 0,
    room_index: u32 = 0,
    layer_item_id: u32 = 0,
    zone_id: u32 = 0,
    sub_layer_index: u32 = 0,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonSeedInfo = struct {
    pub const pb_desc_name = "BigSceneDungeonSeedInfo";
    seed: u32 = 0,
    quest_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonInfo = struct {
    pub const pb_desc_name = "BigSceneDungeonInfo";
    floor_list: std.ArrayList(BigSceneDungeonFloorInfo) = .empty,
    big_scene_id: u32 = 0,
    dungeon_uid: u32 = 0,
    hadal_info: ?BigSceneDungeonHadalInfo = null,
    seed_info: ?BigSceneDungeonSeedInfo = null,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonEnterScNotify = struct {
    pub const pb_desc_name = "BigSceneDungeonEnterScNotify";
    dungeon_info: ?BigSceneDungeonInfo = null,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonHadalEnd = struct {
    pub const pb_desc_name = "BigSceneDungeonHadalEnd";
    fight_result: ?FightResult = null,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonEndInfo = struct {
    pub const pb_desc_name = "BigSceneDungeonEndInfo";
    score: u32 = 0,
    param: u32 = 0,
    end_type: u32 = 0,
    hadal_end: ?BigSceneDungeonHadalEnd = null,

    pub const init: @This() = .{};
};

pub const EndBigSceneDungeonCsReq = struct {
    pub const pb_desc_name = "EndBigSceneDungeonCsReq";
    end_info: ?BigSceneDungeonEndInfo = null,

    pub const init: @This() = .{};
};

pub const EndBigSceneDungeonScRsp = struct {
    pub const pb_desc_name = "EndBigSceneDungeonScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const RestartBigSceneDungeonCsReq = struct {
    pub const pb_desc_name = "RestartBigSceneDungeonCsReq";

    pub const init: @This() = .{};
};

pub const LeaveBigSceneDungeonCsReq = struct {
    pub const pb_desc_name = "LeaveBigSceneDungeonCsReq";

    pub const init: @This() = .{};
};

pub const BigSceneDungeonQuestResult = struct {
    pub const pb_desc_name = "BigSceneDungeonQuestResult";
    quest_id: u32 = 0,
    rank: u32 = 0,
    avatar_contribution_list: std.ArrayList(AvatarContributionInfo) = .empty,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonHadalSummary = struct {
    pub const pb_desc_name = "BigSceneDungeonHadalSummary";
    hadal_summary: ?HadalDungeonSummary = null,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonEndSummary = struct {
    pub const pb_desc_name = "BigSceneDungeonEndSummary";
    hadal_summary: ?BigSceneDungeonHadalSummary = null,
    quest_result: ?BigSceneDungeonQuestResult = null,

    pub const init: @This() = .{};
};

pub const BigSceneDungeonEndScNotify = struct {
    pub const pb_desc_name = "BigSceneDungeonEndScNotify";
    summary: ?BigSceneDungeonEndSummary = null,
    result: u32 = 0,

    pub const init: @This() = .{};
};

pub const EntityMotionInfo = struct {
    pub const pb_desc_name = "EntityMotionInfo";
    entity_id: u32 = 0,
    rotation: ?Vector3 = null,
    position: ?Vector3 = null,

    pub const init: @This() = .{};
};

pub const FloorPositionInfo = struct {
    pub const pb_desc_name = "FloorPositionInfo";
    player_position: ?Vector3 = null,
    player_rotation: ?Vector3 = null,

    pub const init: @This() = .{};
};

pub const GetBigSceneDataCsReq = struct {
    pub const pb_desc_name = "GetBigSceneDataCsReq";

    pub const init: @This() = .{};
};

pub const GetBigSceneDataScRsp = struct {
    pub const pb_desc_name = "GetBigSceneDataScRsp";
    big_scene_team: ?BigSceneTeamData = null,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetFloorActiveGroupListCsReq = struct {
    pub const pb_desc_name = "GetFloorActiveGroupListCsReq";
    floor_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetFloorActiveGroupListScRsp = struct {
    pub const pb_desc_name = "GetFloorActiveGroupListScRsp";
    retcode: i32 = 0,
    group_id_list: std.ArrayList(u32) = .empty,

    pub const init: @This() = .{};
};

pub const GetFloorBlockedGroupListCsReq = struct {
    pub const pb_desc_name = "GetFloorBlockedGroupListCsReq";
    floor_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetFloorBlockedGroupListScRsp = struct {
    pub const pb_desc_name = "GetFloorBlockedGroupListScRsp";
    blocked_group_id_list: std.ArrayList(u32) = .empty,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetFloorGroupMemberListCsReq = struct {
    pub const pb_desc_name = "GetFloorGroupMemberListCsReq";
    floor_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetFloorGroupMemberListScRsp = struct {
    pub const pb_desc_name = "GetFloorGroupMemberListScRsp";
    active_group_member_list: std.ArrayList(GroupMemberId) = .empty,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GroupMemberCreateScNotify = struct {
    pub const pb_desc_name = "GroupMemberCreateScNotify";
    group_member_list: std.ArrayList(GroupMemberId) = .empty,

    pub const init: @This() = .{};
};

pub const GroupMemberId = struct {
    pub const pb_desc_name = "GroupMemberId";
    group_id: u32 = 0,
    config_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const GroupOrderReadyScNotify = struct {
    pub const pb_desc_name = "GroupOrderReadyScNotify";
    group_info: ?SceneGroupInfo = null,

    pub const init: @This() = .{};
};

pub const GroupOrderReasonInfo = struct {
    pub const pb_desc_name = "GroupOrderReasonInfo";
    group_order_reason: i32 = 0,

    pub const init: @This() = .{};
};

pub const RollbackPointInfo = struct {
    pub const pb_desc_name = "RollbackPointInfo";
    name: []const u8 = "",
    position: ?Vector3 = null,
    rotation: ?Vector3 = null,
    group_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const SceneAvatarInfo = struct {
    pub const pb_desc_name = "SceneAvatarInfo";
    avatar_id: i32 = 0,

    pub const init: @This() = .{};
};

pub const SceneEntityAppearScNotify = struct {
    pub const pb_desc_name = "SceneEntityAppearScNotify";
    entity_list: std.ArrayList(SceneEntityInfo) = .empty,
    param: u32 = 0,
    appear_type: i32 = 0,

    pub const init: @This() = .{};
};

pub const SceneEntityInfo = struct {
    pub const pb_desc_name = "SceneEntityInfo";
    entity_id: u32 = 0,
    group_id: u32 = 0,
    config_id: u32 = 0,
    position: ?Vector3 = null,
    rotation: ?Vector3 = null,
    member_variables: std.ArrayList(KeyValue([]const u8, i32)) = .empty,
    entity: ?union(enum) {
        Avatar: SceneAvatarInfo,
        Monster: SceneMonsterInfo,
        Gadget: SceneGadgetInfo,
    } = null,

    pub const init: @This() = .{};
};

pub const SceneEntityMoveCsReq = struct {
    pub const pb_desc_name = "SceneEntityMoveCsReq";
    motion_list: std.ArrayList(EntityMotionInfo) = .empty,
    entity_motion: ?EntityMotionInfo = null,
    floor_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const SceneGadgetInfo = struct {
    pub const pb_desc_name = "SceneGadgetInfo";
    gadget_id: i32 = 0,

    pub const init: @This() = .{};
};

pub const SceneGroupInfo = struct {
    pub const pb_desc_name = "SceneGroupInfo";
    group_id: u32 = 0,
    member_config_id_list: std.ArrayList(u32) = .empty,
    reason: ?GroupOrderReasonInfo = null,

    pub const init: @This() = .{};
};

pub const SceneMonsterInfo = struct {
    pub const pb_desc_name = "SceneMonsterInfo";
    monster_id: i32 = 0,

    pub const init: @This() = .{};
};

pub const Vector3 = struct {
    pub const pb_desc_name = "Vector3";
    x: i32 = 0,
    y: i32 = 0,
    z: i32 = 0,

    pub const init: @This() = .{};
};

// ============================================================================
// 4. 角色、音擎、驱动盘与邦布 (Avatar, Weapon, Drive Disc & Buddy)
// ============================================================================

pub const AvatarActionInfo = struct {
    pub const pb_desc_name = "AvatarActionInfo";
    id: u32 = 0,
    is_unlocked: bool = false,

    pub const init: @This() = .{};
};

pub const AvatarFavoriteCsReq = struct {
    pub const pb_desc_name = "AvatarFavoriteCsReq";
    is_favorite: bool = false,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const AvatarInfo = struct {
    pub const pb_desc_name = "AvatarInfo";
    is_favorite: bool = false,
    dressed_equip_list: std.ArrayList(DressedEquip) = .empty,
    level: u32 = 0,
    rank: u32 = 0,
    exp: u32 = 0,
    cur_weapon_uid: u32 = 0,
    mindscape_tab_state: std.ArrayList(bool) = .empty,
    show_weapon_type: ?AvatarShowWeaponType = null,
    skill_type_level: std.ArrayList(AvatarSkillLevel) = .empty,
    passive_skill_level: u32 = 0,
    id: u32 = 0,
    unlocked_talent_num: u32 = 0,
    is_awake_enabled: bool = false,
    awake_id: u32 = 0,
    avatar_skin_id: u32 = 0,
    cur_form_id: u32 = 0,
    is_awake_available: bool = false,

    pub const init: @This() = .{};
};

pub const AvatarSetAwakeCsReq = struct {
    pub const pb_desc_name = "AvatarSetAwakeCsReq";
    awake_id: u32 = 0,
    avatar_id: u32 = 0,
    is_awake_enabled: bool = false,

    pub const init: @This() = .{};
};

pub const AvatarSetFormCsReq = struct {
    pub const pb_desc_name = "AvatarSetFormCsReq";
    form_id: u32 = 0,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const AvatarShowWeaponToggleCsReq = struct {
    pub const pb_desc_name = "AvatarShowWeaponToggleCsReq";
    show_weapon_type: ?AvatarShowWeaponType = null,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const AvatarSkillLevel = struct {
    pub const pb_desc_name = "AvatarSkillLevel";
    skill_type: u32 = 0,
    level: u32 = 0,

    pub const init: @This() = .{};
};

pub const AvatarSkinDressCsReq = struct {
    pub const pb_desc_name = "AvatarSkinDressCsReq";
    avatar_id: u32 = 0,
    avatar_skin_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const AvatarSkinUnDressCsReq = struct {
    pub const pb_desc_name = "AvatarSkinUnDressCsReq";
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const AvatarSync = struct {
    pub const pb_desc_name = "AvatarSync";
    avatar_list: std.ArrayList(AvatarInfo) = .empty,

    pub const init: @This() = .{};
};

pub const AvatarUnitInfo = struct {
    pub const pb_desc_name = "AvatarUnitInfo";
    avatar_id: u32 = 0,
    properties: std.ArrayList(KeyValue(u32, i32)) = .empty,

    pub const init: @This() = .{};
};

pub const AvatarUnlockAwakeCsReq = struct {
    pub const pb_desc_name = "AvatarUnlockAwakeCsReq";
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const BuddyInfo = struct {
    pub const pb_desc_name = "BuddyInfo";
    level: u32 = 0,
    star: u32 = 0,
    skill_type_level: std.ArrayList(BuddySkillLevel) = .empty,
    rank: u32 = 0,
    id: u32 = 0,
    is_favorite: bool = false,
    exp: u32 = 0,

    pub const init: @This() = .{};
};

pub const BuddySkillLevel = struct {
    pub const pb_desc_name = "BuddySkillLevel";
    level: u32 = 0,
    skill_type: u32 = 0,

    pub const init: @This() = .{};
};

pub const BuddySync = struct {
    pub const pb_desc_name = "BuddySync";
    buddy_list: std.ArrayList(BuddyInfo) = .empty,

    pub const init: @This() = .{};
};

pub const BuddyUnitInfo = struct {
    pub const pb_desc_name = "BuddyUnitInfo";
    buddy_id: u32 = 0,
    properties: std.ArrayList(KeyValue(u32, i32)) = .empty,
    type: ?BuddyUnitType = null,

    pub const init: @This() = .{};
};

pub const DressedEquip = struct {
    pub const pb_desc_name = "DressedEquip";
    index: u32 = 0,
    equip_uid: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipDecomposeCsReq = struct {
    pub const pb_desc_name = "EquipDecomposeCsReq";
    equip_uid_list: std.ArrayList(u32) = .empty,

    pub const init: @This() = .{};
};

pub const EquipDiscardCsReq = struct {
    pub const pb_desc_name = "EquipDiscardCsReq";
    trashed: bool = false,
    equip_uid_list: std.ArrayList(u32) = .empty,
    equip_uid: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipInfo = struct {
    pub const pb_desc_name = "EquipInfo";
    id: u32 = 0,
    lock: bool = false,
    level: u32 = 0,
    propertys: std.ArrayList(EquipProperty) = .empty,
    is_trashed: bool = false,
    sub_propertys: std.ArrayList(EquipProperty) = .empty,
    uid: u32 = 0,
    star: u32 = 0,
    exp: u32 = 0,
    is_locked_flag: bool = false,

    pub const init: @This() = .{};
};

pub const EquipLockCsReq = struct {
    pub const pb_desc_name = "EquipLockCsReq";
    equip_uid_list: std.ArrayList(u32) = .empty,
    locked: bool = false,
    equip_uid: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipProperty = struct {
    pub const pb_desc_name = "EquipProperty";
    base_value: u32 = 0,
    add_value: u32 = 0,
    key: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipmentDressCsReq = struct {
    pub const pb_desc_name = "EquipmentDressCsReq";
    equip_uid: u32 = 0,
    dress_index: u32 = 0,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipmentDressParam = struct {
    pub const pb_desc_name = "EquipmentDressParam";
    dress_index: u32 = 0,
    equip_uid: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipmentSuitDressCsReq = struct {
    pub const pb_desc_name = "EquipmentSuitDressCsReq";
    param_list: std.ArrayList(EquipmentDressParam) = .empty,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const EquipmentUnDressCsReq = struct {
    pub const pb_desc_name = "EquipmentUnDressCsReq";
    undress_index_list: std.ArrayList(u32) = .empty,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetAvatarDataCsReq = struct {
    pub const pb_desc_name = "GetAvatarDataCsReq";

    pub const init: @This() = .{};
};

pub const GetAvatarDataScRsp = struct {
    pub const pb_desc_name = "GetAvatarDataScRsp";
    retcode: i32 = 0,
    avatar_list: std.ArrayList(AvatarInfo) = .empty,

    pub const init: @This() = .{};
};

pub const GetBuddyDataCsReq = struct {
    pub const pb_desc_name = "GetBuddyDataCsReq";

    pub const init: @This() = .{};
};

pub const GetBuddyDataScRsp = struct {
    pub const pb_desc_name = "GetBuddyDataScRsp";
    buddy_list: std.ArrayList(BuddyInfo) = .empty,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetEquipDataCsReq = struct {
    pub const pb_desc_name = "GetEquipDataCsReq";

    pub const init: @This() = .{};
};

pub const GetEquipDataScRsp = struct {
    pub const pb_desc_name = "GetEquipDataScRsp";
    retcode: i32 = 0,
    equip_list: std.ArrayList(EquipInfo) = .empty,

    pub const init: @This() = .{};
};

pub const GetItemDataCsReq = struct {
    pub const pb_desc_name = "GetItemDataCsReq";

    pub const init: @This() = .{};
};

pub const GetItemDataScRsp = struct {
    pub const pb_desc_name = "GetItemDataScRsp";
    material_list: std.ArrayList(MaterialInfo) = .empty,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetWeaponDataCsReq = struct {
    pub const pb_desc_name = "GetWeaponDataCsReq";

    pub const init: @This() = .{};
};

pub const GetWeaponDataScRsp = struct {
    pub const pb_desc_name = "GetWeaponDataScRsp";
    retcode: i32 = 0,
    weapon_list: std.ArrayList(WeaponInfo) = .empty,

    pub const init: @This() = .{};
};

pub const ItemSync = struct {
    pub const pb_desc_name = "ItemSync";
    del_ids_1: std.ArrayList(u32) = .empty,
    equip_list: std.ArrayList(EquipInfo) = .empty,
    del_ids_5: std.ArrayList(u32) = .empty,
    del_ids_6: std.ArrayList(u32) = .empty,
    del_ids_7: std.ArrayList(u32) = .empty,
    weapon_list: std.ArrayList(WeaponInfo) = .empty,
    del_ids_10: std.ArrayList(u32) = .empty,
    material_list: std.ArrayList(MaterialInfo) = .empty,
    del_ids_14: std.ArrayList(u32) = .empty,
    del_ids_15: std.ArrayList(u32) = .empty,

    pub const init: @This() = .{};
};

pub const MaterialInfo = struct {
    pub const pb_desc_name = "MaterialInfo";
    id: u32 = 0,
    count: i32 = 0,

    pub const init: @This() = .{};
};

pub const MindscapeChangeTabStateCsReq = struct {
    pub const pb_desc_name = "MindscapeChangeTabStateCsReq";
    mindscape_tab_state: std.ArrayList(bool) = .empty,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const ModAvatarCsReq = struct {
    pub const pb_desc_name = "ModAvatarCsReq";
    control_avatar_id: u32 = 0,
    avatar_id: u32 = 0,
    type: ?ModAvatarType = null,
    control_guise_avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const ModPostGirlCsReq = struct {
    pub const pb_desc_name = "ModPostGirlCsReq";
    show_post_girl_id_list: std.ArrayList(u32) = .empty,
    post_girl_random_toggle: bool = false,

    pub const init: @This() = .{};
};

pub const PlayerAccessoryData = struct {
    pub const pb_desc_name = "PlayerAccessoryData";
    control_guise_avatar_id: u32 = 0,
    player_accessory_list: std.ArrayList(PlayerAccessoryInfo) = .empty,
    control_guise_avatar_skin_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const PlayerAccessoryInfo = struct {
    pub const pb_desc_name = "PlayerAccessoryInfo";
    avatar_skin_id: u32 = 0,
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const PlayerAccessorySync = struct {
    pub const pb_desc_name = "PlayerAccessorySync";
    player_accessory_list: std.ArrayList(PlayerAccessoryInfo) = .empty,
    control_guise_avatar_skin_id: u32 = 0,
    control_guise_avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const PostGirlInfo = struct {
    pub const pb_desc_name = "PostGirlInfo";
    post_girl_item_list: std.ArrayList(PostGirlItem) = .empty,
    show_post_girl_id_list: std.ArrayList(u32) = .empty,
    post_girl_random_toggle: bool = false,

    pub const init: @This() = .{};
};

pub const PostGirlItem = struct {
    pub const pb_desc_name = "PostGirlItem";
    id: u32 = 0,

    pub const init: @This() = .{};
};

pub const PostGirlSync = struct {
    pub const pb_desc_name = "PostGirlSync";
    show_post_girl_id_list: std.ArrayList(u32) = .empty,
    post_girl_random_toggle: bool = false,

    pub const init: @This() = .{};
};

pub const QuickTeam = struct {
    pub const pb_desc_name = "QuickTeam";
    slot: u32 = 0,
    buddy_list: std.ArrayList(QuickTeamBuddy) = .empty,
    avatar_list: std.ArrayList(QuickTeamAvatar) = .empty,
    name: []const u8 = "",

    pub const init: @This() = .{};
};

pub const QuickTeamAvatar = struct {
    pub const pb_desc_name = "QuickTeamAvatar";
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const QuickTeamBuddy = struct {
    pub const pb_desc_name = "QuickTeamBuddy";
    buddy_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const QuickTeamData = struct {
    pub const pb_desc_name = "QuickTeamData";
    quick_team_list: std.ArrayList(QuickTeam) = .empty,

    pub const init: @This() = .{};
};

pub const QuickTeamEditCsReq = struct {
    pub const pb_desc_name = "QuickTeamEditCsReq";
    quick_team: ?QuickTeamData = null,

    pub const init: @This() = .{};
};

pub const QuickTeamModNameCsReq = struct {
    pub const pb_desc_name = "QuickTeamModNameCsReq";
    name: []const u8 = "",
    slot: u32 = 0,

    pub const init: @This() = .{};
};

pub const QuickTeamSync = struct {
    pub const pb_desc_name = "QuickTeamSync";
    quick_team_list: std.ArrayList(QuickTeam) = .empty,

    pub const init: @This() = .{};
};

pub const SavePlayerAccessoryCsReq = struct {
    pub const pb_desc_name = "SavePlayerAccessoryCsReq";
    player_accessory: ?PlayerAccessoryInfo = null,

    pub const init: @This() = .{};
};

pub const WeaponDressCsReq = struct {
    pub const pb_desc_name = "WeaponDressCsReq";
    avatar_id: u32 = 0,
    weapon_uid: u32 = 0,

    pub const init: @This() = .{};
};

pub const WeaponInfo = struct {
    pub const pb_desc_name = "WeaponInfo";
    refine_level: u32 = 0,
    uid: u32 = 0,
    exp: u32 = 0,
    id: u32 = 0,
    level: u32 = 0,
    lock: bool = false,
    star: u32 = 0,

    pub const init: @This() = .{};
};

pub const WeaponUnDressCsReq = struct {
    pub const pb_desc_name = "WeaponUnDressCsReq";
    avatar_id: u32 = 0,

    pub const init: @This() = .{};
};

// ============================================================================
// 5. 战斗、危局与训练 (Battle, Hadal & Training)
// ============================================================================

pub const AbyssArpeggioGetDataCsReq = struct {
    pub const pb_desc_name = "AbyssArpeggioGetDataCsReq";

    pub const init: @This() = .{};
};

pub const AbyssGetDataCsReq = struct {
    pub const pb_desc_name = "AbyssGetDataCsReq";

    pub const init: @This() = .{};
};

pub const AvatarContributionInfo = struct {
    pub const pb_desc_name = "AvatarContributionInfo";
    avatar_id: u32 = 0,
    contribution: u32 = 0,

    pub const init: @This() = .{};
};

pub const BattleAnomalyStats = struct {
    pub const pb_desc_name = "BattleAnomalyStats";
    anomaly_type: u32 = 0,
    count: u32 = 0,
    damage: i64 = 0,

    pub const init: @This() = .{};
};

pub const BattleAvatarStats = struct {
    pub const pb_desc_name = "BattleAvatarStats";
    avatar_id: u32 = 0,
    alive: u32 = 0,
    max_hp: i32 = 0,
    init_hp: i32 = 0,
    damage: i64 = 0,
    skill_list: std.ArrayList(BattleSkillStats) = .empty,
    cur_hp: i32 = 0,
    skill_damage: i64 = 0,
    anomaly_list: std.ArrayList(BattleAnomalyStats) = .empty,

    pub const init: @This() = .{};
};

pub const BattleBuddyStats = struct {
    pub const pb_desc_name = "BattleBuddyStats";
    buddy_id: u32 = 0,
    damage: i64 = 0,

    pub const init: @This() = .{};
};

pub const BattleDataRecord = struct {
    pub const pb_desc_name = "BattleDataRecord";
    avatar_member_list: std.ArrayList(BattleRecordMemberData) = .empty,
    buddy_member_data: ?BattleRecordMemberData = null,

    pub const init: @This() = .{};
};

pub const BattleInfo = struct {
    pub const pb_desc_name = "BattleInfo";
    battle_info: ?BossBattleInfo = null,

    pub const init: @This() = .{};
};

pub const BattleRecordMemberData = struct {
    pub const pb_desc_name = "BattleRecordMemberData";
    avatar_id: u32 = 0,
    buddy_id: u32 = 0,
    damage: u32 = 0,
    stun: u32 = 0,
    element_abnormal_accumulation: u32 = 0,
    recover: u32 = 0,
    shield: u32 = 0,

    pub const init: @This() = .{};
};

pub const BattleSkillStats = struct {
    pub const pb_desc_name = "BattleSkillStats";
    skill_id: u32 = 0,
    damage: i64 = 0,
    level: u32 = 0,
    skill_type: u32 = 0,

    pub const init: @This() = .{};
};

pub const BattleStatistics = struct {
    pub const pb_desc_name = "BattleStatistics";
    scene_id: u32 = 0,
    duration_sec: i64 = 0,
    result: i32 = 0,
    avatar_list: std.ArrayList(BattleAvatarStats) = .empty,
    star: i32 = 0,
    buddy_list: std.ArrayList(BattleBuddyStats) = .empty,
    duration_ms: i64 = 0,

    pub const init: @This() = .{};
};

pub const BeginBossBattleCsReq = struct {
    pub const pb_desc_name = "BeginBossBattleCsReq";
    level: u32 = 0,
    quest_id: u32 = 0,
    buddy_id_list: std.ArrayList(u32) = .empty,
    avatar_id_list: std.ArrayList(u32) = .empty,

    pub const init: @This() = .{};
};

pub const BossBattleDungeonInfo = struct {
    pub const pb_desc_name = "BossBattleDungeonInfo";
    difficulty: u32 = 0,

    pub const init: @This() = .{};
};

pub const BossBattleInfo = struct {
    pub const pb_desc_name = "BossBattleInfo";
    boss: ?BossInfo = null,
    double_elite: ?DoubleEliteInfo = null,

    pub const init: @This() = .{};
};

pub const BossInfo = struct {
    pub const pb_desc_name = "BossInfo";
    unlocked_difficulty_list: std.ArrayList(u32) = .empty,
    last_difficulty: u32 = 0,

    pub const init: @This() = .{};
};

pub const DoubleEliteDungeonInfo = struct {
    pub const pb_desc_name = "DoubleEliteDungeonInfo";
    difficulty: u32 = 0,

    pub const init: @This() = .{};
};

pub const DoubleEliteInfo = struct {
    pub const pb_desc_name = "DoubleEliteInfo";
    selected_difficulty: u32 = 0,
    unlocked_difficulty_list: std.ArrayList(u32) = .empty,
    progress_list: std.ArrayList(DoubleEliteProgress) = .empty,

    pub const init: @This() = .{};
};

pub const DoubleEliteProgress = struct {
    pub const pb_desc_name = "DoubleEliteProgress";
    is_init: bool = false,
    quest_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const DungeonInfo = struct {
    pub const pb_desc_name = "DungeonInfo";
    buddy: ?BuddyUnitInfo = null,
    quest_id: u32 = 0,
    avatar_list: std.ArrayList(AvatarUnitInfo) = .empty,
    dungeon_package_info: ?DungeonPackageInfo = null,
    double_elite_dungeon: ?DoubleEliteDungeonInfo = null,
    buddy_list: std.ArrayList(BuddyUnitInfo) = .empty,
    quest_type: u32 = 0,
    boss_battle_dungeon: ?BossBattleDungeonInfo = null,

    pub const init: @This() = .{};
};

pub const DungeonPackageInfo = struct {
    pub const pb_desc_name = "DungeonPackageInfo";
    avatar_list: std.ArrayList(AvatarInfo) = .empty,
    buddy_list: std.ArrayList(BuddyInfo) = .empty,
    equip_list: std.ArrayList(EquipInfo) = .empty,
    weapon_list: std.ArrayList(WeaponInfo) = .empty,

    pub const init: @This() = .{};
};

pub const DungeonQuestFinishedScNotify = struct {
    pub const pb_desc_name = "DungeonQuestFinishedScNotify";
    avatar_contribution_list: std.ArrayList(AvatarContributionInfo) = .empty,
    quest_id: u32 = 0,
    rank: u32 = 0,
    result: u32 = 0,
    dungeon_summary: ?DungeonSummary = null,

    pub const init: @This() = .{};
};

pub const DungeonSummary = struct {
    pub const pb_desc_name = "DungeonSummary";
    hadal_summary: ?HadalDungeonSummary = null,

    pub const init: @This() = .{};
};

pub const EndBattleCsReq = struct {
    pub const pb_desc_name = "EndBattleCsReq";
    fight_result: ?FightResult = null,

    pub const init: @This() = .{};
};

pub const EndBattleScRsp = struct {
    pub const pb_desc_name = "EndBattleScRsp";
    fight_settle: ?FightSettle = null,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const FightResult = struct {
    pub const pb_desc_name = "FightResult";
    result: i32 = 0,
    star: i32 = 0,
    battle_stats_raw: []const u8 = "",
    total_time: u32 = 0,
    battle_data_record: ?BattleDataRecord = null,

    pub const init: @This() = .{};
};

pub const FightSceneData = struct {
    pub const pb_desc_name = "FightSceneData";
    scene_perform: ?ScenePerformInfo = null,
    scene_reward: ?SceneRewardInfo = null,

    pub const init: @This() = .{};
};

pub const FightSettle = struct {
    pub const pb_desc_name = "FightSettle";
    rank: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetBattleInfoCsReq = struct {
    pub const pb_desc_name = "GetBattleInfoCsReq";

    pub const init: @This() = .{};
};

pub const GetBattleInfoScRsp = struct {
    pub const pb_desc_name = "GetBattleInfoScRsp";
    retcode: i32 = 0,
    battle_info: ?BattleInfo = null,

    pub const init: @This() = .{};
};

pub const GetHadalZoneDataCsReq = struct {
    pub const pb_desc_name = "GetHadalZoneDataCsReq";

    pub const init: @This() = .{};
};

pub const GetHadalZoneDataScRsp = struct {
    pub const pb_desc_name = "GetHadalZoneDataScRsp";
    retcode: i32 = 0,
    hadal_entrance_list: std.ArrayList(HadalEntranceInfo) = .empty,

    pub const init: @This() = .{};
};

pub const HadalDungeonSummary = struct {
    pub const pb_desc_name = "HadalDungeonSummary";
    battle_data_record_map: std.ArrayList(KeyValue(u32, ?BattleDataRecord)) = .empty,

    pub const init: @This() = .{};
};

pub const HadalEntranceInfo = struct {
    pub const pb_desc_name = "HadalEntranceInfo";
    entrance_type: ?EntranceType = null,
    entrance_id: u32 = 0,
    state: ?EntranceState = null,
    cur_zone_record: ?ZoneRecord = null,

    pub const init: @This() = .{};
};

pub const HadalEntranceSync = struct {
    pub const pb_desc_name = "HadalEntranceSync";
    entrance_id: u32 = 0,
    state: ?EntranceState = null,
    cur_zone_record_sync: ?ZoneRecord = null,

    pub const init: @This() = .{};
};

pub const HadalStatEndRoomCsReq = struct {
    pub const pb_desc_name = "HadalStatEndRoomCsReq";
    result: ?FightResult = null,

    pub const init: @This() = .{};
};

pub const HadalZoneSceneData = struct {
    pub const pb_desc_name = "HadalZoneSceneData";
    second_room_avatar_id_list: std.ArrayList(u32) = .empty,
    room_index: u32 = 0,
    first_room_buddy_id: u32 = 0,
    layer_index: u32 = 0,
    zone_id: u32 = 0,
    first_room_avatar_id_list: std.ArrayList(u32) = .empty,
    scene_perform: ?ScenePerformInfo = null,
    second_room_buddy_id: u32 = 0,
    layer_item_id: u32 = 0,

    pub const init: @This() = .{};
};

pub const HadalZoneSync = struct {
    pub const pb_desc_name = "HadalZoneSync";
    sync_entrance_list: std.ArrayList(HadalEntranceSync) = .empty,

    pub const init: @This() = .{};
};

pub const LayerRecord = struct {
    pub const pb_desc_name = "LayerRecord";
    total_time: u32 = 0,
    layer_index: u32 = 0,
    status: ?LayerStatus = null,
    avatar_id_list: std.ArrayList(u32) = .empty,
    layer_item_id: u32 = 0,
    room_index: u32 = 0,
    battle_data_record_map: std.ArrayList(KeyValue(u32, ?BattleDataRecord)) = .empty,

    pub const init: @This() = .{};
};

pub const RestartHadalZoneBattleCsReq = struct {
    pub const pb_desc_name = "RestartHadalZoneBattleCsReq";

    pub const init: @This() = .{};
};

pub const RestartHadalZoneBattleScRsp = struct {
    pub const pb_desc_name = "RestartHadalZoneBattleScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const StartHadalZoneBattleCsReq = struct {
    pub const pb_desc_name = "StartHadalZoneBattleCsReq";
    first_room_buddy_id: u32 = 0,
    room_index: u32 = 0,
    second_room_buddy_id: u32 = 0,
    first_room_avatar_id_list: std.ArrayList(u32) = .empty,
    second_room_avatar_id_list: std.ArrayList(u32) = .empty,
    layer_item_id: u32 = 0,
    zone_id: u32 = 0,
    layer_index: u32 = 0,

    pub const init: @This() = .{};
};

pub const StartHadalZoneBattleScRsp = struct {
    pub const pb_desc_name = "StartHadalZoneBattleScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const StartTrainingQuestCsReq = struct {
    pub const pb_desc_name = "StartTrainingQuestCsReq";
    buddy_id: u32 = 0,
    quest_id: u32 = 0,
    avatar_id_list: std.ArrayList(u32) = .empty,

    pub const init: @This() = .{};
};

pub const ZoneRecord = struct {
    pub const pb_desc_name = "ZoneRecord";
    zone_id: u32 = 0,
    layer_record_list: std.ArrayList(LayerRecord) = .empty,
    begin_timestamp: i64 = 0,
    end_timestamp: i64 = 0,

    pub const init: @This() = .{};
};

// ============================================================================
// 6. 杂项与系统设置 (Misc & System Settings)
// ============================================================================

pub const ArchiveData = struct {
    pub const pb_desc_name = "ArchiveData";

    pub const init: @This() = .{};
};

pub const BusinessCardData = struct {
    pub const pb_desc_name = "BusinessCardData";

    pub const init: @This() = .{};
};

pub const BusinessCardSync = struct {
    pub const pb_desc_name = "BusinessCardSync";

    pub const init: @This() = .{};
};

pub const CameraMasterModeToggleCsReq = struct {
    pub const pb_desc_name = "CameraMasterModeToggleCsReq";
    master_mode: bool = false,

    pub const init: @This() = .{};
};

pub const CameraStickersInfo = struct {
    pub const pb_desc_name = "CameraStickersInfo";
    id: u32 = 0,
    is_unlocked: bool = false,

    pub const init: @This() = .{};
};

pub const GetArchiveDataCsReq = struct {
    pub const pb_desc_name = "GetArchiveDataCsReq";

    pub const init: @This() = .{};
};

pub const GetArchiveDataScRsp = struct {
    pub const pb_desc_name = "GetArchiveDataScRsp";
    archive_data: ?ArchiveData = null,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetHollowDataCsReq = struct {
    pub const pb_desc_name = "GetHollowDataCsReq";

    pub const init: @This() = .{};
};

pub const GetHollowDataScRsp = struct {
    pub const pb_desc_name = "GetHollowDataScRsp";
    retcode: i32 = 0,
    hollow_data: ?HollowData = null,

    pub const init: @This() = .{};
};

pub const GetMiscDataCsReq = struct {
    pub const pb_desc_name = "GetMiscDataCsReq";

    pub const init: @This() = .{};
};

pub const GetMiscDataScRsp = struct {
    pub const pb_desc_name = "GetMiscDataScRsp";
    data: ?MiscData = null,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetQuestDataCsReq = struct {
    pub const pb_desc_name = "GetQuestDataCsReq";
    quest_type: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetQuestDataScRsp = struct {
    pub const pb_desc_name = "GetQuestDataScRsp";
    retcode: i32 = 0,
    quest_type: u32 = 0,
    quest_data: ?QuestData = null,

    pub const init: @This() = .{};
};

pub const GetSystemSettingsCsReq = struct {
    pub const pb_desc_name = "GetSystemSettingsCsReq";
    type: u32 = 0,

    pub const init: @This() = .{};
};

pub const GetSystemSettingsScRsp = struct {
    pub const pb_desc_name = "GetSystemSettingsScRsp";
    type: u32 = 0,
    system_settings: ?SystemSettings = null,
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const GetWishlistDataCsReq = struct {
    pub const pb_desc_name = "GetWishlistDataCsReq";

    pub const init: @This() = .{};
};

pub const GetWishlistDataScRsp = struct {
    pub const pb_desc_name = "GetWishlistDataScRsp";
    retcode: i32 = 0,

    pub const init: @This() = .{};
};

pub const HollowData = struct {
    pub const pb_desc_name = "HollowData";

    pub const init: @This() = .{};
};

pub const InputSettings = struct {
    pub const pb_desc_name = "InputSettings";
    input_key_map: std.ArrayList(KeyValue(u32, i32)) = .empty,

    pub const init: @This() = .{};
};

pub const MiscData = struct {
    pub const pb_desc_name = "MiscData";
    quick_team: ?QuickTeamData = null,
    unlock: ?UnlockInfo = null,
    post_girl: ?PostGirlInfo = null,
    teleport: ?TeleportUnlockInfo = null,
    photo_camera: ?PhotoCameraData = null,
    player_accessory: ?PlayerAccessoryData = null,
    business_card: ?BusinessCardData = null,

    pub const init: @This() = .{};
};

pub const MiscSync = struct {
    pub const pb_desc_name = "MiscSync";
    photo_camera: ?PhotoCameraSync = null,
    quick_team: ?QuickTeamSync = null,
    business_card: ?BusinessCardSync = null,
    post_girl: ?PostGirlSync = null,
    player_accessory: ?PlayerAccessorySync = null,

    pub const init: @This() = .{};
};

pub const ModSystemSettingsCsReq = struct {
    pub const pb_desc_name = "ModSystemSettingsCsReq";
    input_settings: ?InputSettings = null,
    type: u32 = 0,

    pub const init: @This() = .{};
};

pub const PhotoCameraData = struct {
    pub const pb_desc_name = "PhotoCameraData";
    master_mode: bool = false,
    photo_filter: std.ArrayList(PhotoFilterInfo) = .empty,
    camera_stickers: std.ArrayList(CameraStickersInfo) = .empty,
    avatar_action: std.ArrayList(AvatarActionInfo) = .empty,
    photo_frame: std.ArrayList(PhotoFrameInfo) = .empty,

    pub const init: @This() = .{};
};

pub const PhotoCameraSync = struct {
    pub const pb_desc_name = "PhotoCameraSync";
    avatar_action: std.ArrayList(AvatarActionInfo) = .empty,
    camera_stickers: std.ArrayList(CameraStickersInfo) = .empty,
    photo_filter: std.ArrayList(PhotoFilterInfo) = .empty,
    photo_frame: std.ArrayList(PhotoFrameInfo) = .empty,
    master_mode: bool = false,

    pub const init: @This() = .{};
};

pub const PhotoFilterInfo = struct {
    pub const pb_desc_name = "PhotoFilterInfo";
    is_unlocked: bool = false,
    id: u32 = 0,

    pub const init: @This() = .{};
};

pub const PhotoFrameInfo = struct {
    pub const pb_desc_name = "PhotoFrameInfo";
    is_unlocked: bool = false,
    id: u32 = 0,

    pub const init: @This() = .{};
};

pub const QuestCollection = struct {
    pub const pb_desc_name = "QuestCollection";
    quest_type: u32 = 0,
    quest_list: std.ArrayList(QuestInfo) = .empty,

    pub const init: @This() = .{};
};

pub const QuestData = struct {
    pub const pb_desc_name = "QuestData";
    quest_collection_list: std.ArrayList(QuestCollection) = .empty,

    pub const init: @This() = .{};
};

pub const QuestInfo = struct {
    pub const pb_desc_name = "QuestInfo";
    state: ?QuestState = null,
    begin_timestamp: i64 = 0,
    id: u32 = 0,

    pub const init: @This() = .{};
};

pub const SystemSettings = struct {
    pub const pb_desc_name = "SystemSettings";
    input_settings_map: std.ArrayList(KeyValue(u32, ?InputSettings)) = .empty,

    pub const init: @This() = .{};
};

pub const UnlockInfo = struct {
    pub const pb_desc_name = "UnlockInfo";
    unlocked_list: std.ArrayList(i32) = .empty,

    pub const init: @This() = .{};
};

pub const VideoGetInfoCsReq = struct {
    pub const pb_desc_name = "VideoGetInfoCsReq";

    pub const init: @This() = .{};
};

pub const VideoGetInfoScRsp = struct {
    pub const pb_desc_name = "VideoGetInfoScRsp";
    retcode: i32 = 0,
    video_key_map: std.ArrayList(KeyValue(u32, u64)) = .empty,
    video_key_v2_map: std.ArrayList(KeyValue(u32, []const u8)) = .empty,

    pub const init: @This() = .{};
};
