/datum/config_entry/flag/enable_voicechat

/// Listening port of coturn. Its other settings are in config/turnserver.conf, which only coturn reads
/datum/config_entry/number/port_voicechat_turn
	min_val = 1024
	default = 3478
	max_val = 49151 // above this are the ports that coturn relays through by default
	protection = CONFIG_ENTRY_LOCKED | CONFIG_ENTRY_HIDDEN

/datum/config_entry/number/port_voicechat
	min_val = 1024
	default = 3000
	max_val = 65535
	protection = CONFIG_ENTRY_LOCKED | CONFIG_ENTRY_HIDDEN
