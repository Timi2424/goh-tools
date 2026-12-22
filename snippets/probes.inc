;/*=====================================================================
;// probes.inc - ready-made blocks that force the engine to confirm
;//
;// This is NOT a file to include. It is a catalogue of blocks to paste.
;// Each one says: what it proves, where to paste it and what to look for.
;//
;// WHY IT EXISTS: six test runs went into debugging behaviour in a file the
;// game never read at all. Silence in the log does not tell success from
;// failure - a successful spawn, emit or owner change logs nothing.
;//
;// RULE 1: a probe must not depend on the thing under test.
;//   Two of our beacons had the selector {tag c47_d}. When the tag did not
;//   match they stayed silent - and proved nothing. If you are testing a tag,
;//   the probe must not use it. If you are testing a plane, the probe must
;//   not select it.
;//
;// RULE 2: first prove that the code reaches the engine.
;//   Only then debug why it does something other than what you want.
;//
;// Every construct below comes from real game (or mod) files. A name found in
;// the binary is not proof that the syntax is allowed.
;//
;// Marker: everything is named goh_probe / GOH_PROBE so tools/report.pl and
;// tools/lab.pl find it in the log. Replace TAG_UNDER_TEST with your tag.
;//=====================================================================*/


;/*---------------------------------------------------------------------
;// PROBE 1: IS THIS FILE ALIVE AT ALL?            (parse time)
;//
;// The cheapest and strongest probe there is. Any unknown key in a data
;// file aborts loading, and the engine prints the LOAD PATH, the FILE, the
;// LINE NUMBER and the token itself, marked with <<.
;//
;// Where: anywhere in the .def / .ext / .inc under test
;// Look for: "unexpected token (eResource.cpp:102)"
;//           or "(eInteractionEntityInfo.cpp:66)"
;// NOTE: this does NOT go to game.log but to
;//   Documents/My Games/gates of hell/log/minidumps/*.crash.mdmp.log
;// tools/report.pl reads both files (PROBES section).
;// Reading: message present = file is alive. No message = file is DEAD.
;//
;// NOTE: this aborts loading on purpose. Remove it after reading.
;//-------------------------------------------------------------------*/

	{GOH_PROBE_IS_THIS_FILE_ALIVE 1}


;/*---------------------------------------------------------------------
;// PROBE 2: DID THE TRIGGER FIRE?                 (game time, screen)
;//
;// A timer on the HUD. Visible at once, no log reading, no pausing.
;// Empty condition = fires once, right after the mission starts.
;//
;// Where: the {triggers} list in a .mi or dcg_script.inc
;// Reading: a timer appeared = the trigger works.
;//
;// Syntax from real use: detect_errors.mi in the game's paks.
;//-------------------------------------------------------------------*/

	{"goh_probe/trigger_alive"
		{condition
		}
		{actions
			{"timer"
				{time 999}
				{title "goh_probe_trigger"}
			}
		}
	}


;/*---------------------------------------------------------------------
;// PROBE 3: DID THE TRIGGER FIRE?                 (game time, log)
;//
;// When the timer gets in the way, or you want a trace in the log instead
;// of on screen. A waypoint number that does not exist writes a log line.
;//
;// The selector is {tag _user} ON PURPOSE - in Conquest every player unit
;// has that tag, so the probe depends on nothing you are testing.
;//
;// Where: {actions} of the trigger under test
;// Look for in the log: "Waypoint 999999 not found"
;//
;// Condition: the selector must catch AT LEAST ONE unit. With nobody to
;// send, the engine may not look for the waypoint at all and the probe
;// stays silent even though the trigger ran. In a lab mission use a tag
;// that your lab units have.
;//-------------------------------------------------------------------*/

	{"waypoint"
		{who
			{type actor}
			{actors
				{ignore_captured_by_user 0}
				{tag _user}
			}
		}
		{action
			{type start}
			{waypoint "999999"}
		}
	}


;/*---------------------------------------------------------------------
;// PROBE 4: READ A NUMBER OUT OF THE GAME         (game time, screen)
;//
;// The timer shows a number, so it CAN SERVE AS A DISPLAY. A switch over
;// the cases, each with a different number - one run returns a value
;// instead of one bit.
;//
;// Below: reading the OWNER NUMBER of an entity. The {player "N"} clause
;// in a selector is documented in the mission editor manual ("entities of
;// the indicated player only are selected") and really used in
;// multi.pak -> fr-kharkov/frontlines.mi.
;//
;// Where: the {triggers} list
;// Reading: timer 11 = player 1, 22 = player 2, ... 99 = nobody's.
;//
;// For a second entity in the same run use other numbers (110, 120...),
;// so both answers can be told apart on one screen.
;//-------------------------------------------------------------------*/

	{"goh_probe/whose_is_it"
		{condition
			{terms
				{"1.entities"
					{selector
						{ignore_captured_by_user 0}
						{tag TAG_UNDER_TEST}
					}
				}
			}
		}
		{actions
			{"switch"
				{"case"
					{condition
						{type entities}
						{selector
							{ignore_captured_by_user 0}
							{tag TAG_UNDER_TEST}
							{player "1"}
						}
					}
					{"timer" {time 11} {title "goh_probe_owner"}}
				}
				{"case"
					{condition
						{type entities}
						{selector
							{ignore_captured_by_user 0}
							{tag TAG_UNDER_TEST}
							{player "2"}
						}
					}
					{"timer" {time 22} {title "goh_probe_owner"}}
				}
				{"case"
					{condition
						{type entities}
						{selector
							{ignore_captured_by_user 0}
							{tag TAG_UNDER_TEST}
							{player "3"}
						}
					}
					{"timer" {time 33} {title "goh_probe_owner"}}
				}
				{"case"
					{condition
						{type entities}
						{selector
							{ignore_captured_by_user 0}
							{tag TAG_UNDER_TEST}
							{player "4"}
						}
					}
					{"timer" {time 44} {title "goh_probe_owner"}}
				}
				{"default"
					{"timer" {time 99} {title "goh_probe_owner"}}
				}
			}
		}
	}


;/*---------------------------------------------------------------------
;// PROBE 5: DOES THE SELECTOR CATCH ANYTHING?     (game time, screen)
;//
;// Before you believe an action does not work, check that the selector
;// hits. {"delete"} is brutal but unambiguous: if the entity disappears,
;// the selector definitely caught it. That is how we established that
;// {"emit"} failed NOT because of the selector.
;//
;// Where: {actions}, instead of the action under test
;// Reading: the entity vanished = the selector is fine, the action is to blame.
;//-------------------------------------------------------------------*/

	{"delete"
		{selector
			{ignore_captured_by_user 0}
			{tag TAG_UNDER_TEST}
			{type vehicle}
		}
	}


;/*---------------------------------------------------------------------
;// PROBE 6: DID THE ENTITY SCRIPT REACH THIS POINT?
;//
;// !!! UNVERIFIED - check it in the lab first !!!
;//
;// Entity script context (.inc, an {on ...} block) - there are no triggers
;// and no timer here. Idea: a bone that does not exist, and the binary has
;// the message "Bone %s not found in %s". We do not know yet whether that
;// message comes from a spawn on a bone or from something else - and a
;// non-existent ENTITY in {spawn} is the most common cause of a crash.
;//
;// That is why the entity is real: spheredust_norm, used 12 times in
;// gamelogic.pak as {spawn "spheredust_norm" "fx_sandbag2"}. Only the bone
;// is fake.
;//
;// Where: inside {on "name"} in set/interaction_entity/*.inc
;// Look for in the log: "Bone GOH_PROBE_BONE not found in"
;//-------------------------------------------------------------------*/

	{spawn "spheredust_norm" "GOH_PROBE_BONE"}


;/*---------------------------------------------------------------------
;// WHAT A PROBE WILL NOT DO
;//
;// "Remap actor_id" is logged ONLY while a map loads. Everything that
;// happens during the battle is invisible in the log until you force a
;// message yourself.
;//
;// So every change must either have an effect the player can see, or have
;// a probe wired in. The third option - "let's see if it worked" - cost us
;// more than all the other mistakes together.
;//-------------------------------------------------------------------*/
