import { useState } from 'react';
import { LabeledList, Section, Stack, Tabs } from 'tgui-core/components';
import { BooleanLike } from 'tgui-core/react';

import { useBackend } from '../backend';
import { Window } from '../layouts';
import {
  Objective,
  ObjectivePrintout,
  ReplaceObjectivesButton,
} from './common/Objectives';

type Form = 'Combat' | 'Carrier' | 'Constructor' | 'Overseer';
type GuideTab = 'Overview' | Form;
type GuideEntry = { label: string; text: string };
type Guide = { summary: string; entries: GuideEntry[] };
type HiveStatus = {
  growths: number;
  living_units: number;
  ai_units: number;
  ai_cap: number;
  ai_infestors: number;
  ai_infestor_cap: number;
};

type Data = {
  current_form?: Form;
  objectives: Objective[];
  can_change_objective: BooleanLike;
  hive_status?: HiveStatus;
};

const tabs: GuideTab[] = [
  'Overview',
  'Combat',
  'Carrier',
  'Constructor',
  'Overseer',
];

const guides: Record<Form, Guide> = {
  Combat: {
    summary:
      'Fight for the infestation and evolve into a specialized Flood unit.',
    entries: [
      {
        label: 'Equipment',
        text: 'Flood Combat spawns empty-handed. You can pick up and use ordinary station equipment and guns. AI Flood Combat prioritizes loaded guns, then grenades, then weapons that deal more than 15 brute or burn damage when wielded, powered, or thrown. Unarmed Flood seek weapons even during a fight. They also recover weapons from fallen enemies and drop empty guns. No normal spawn starts with a gun.',
      },
      {
        label: 'Evolution',
        text: 'Use Evolve Flood to become a Flood Carrier or Flood Constructor. Constructors can become overseers when the hive has no living overseer and the death penalty has ended. Flood Combat cannot produce infectors directly.',
      },
      {
        label: 'Infected hosts',
        text: 'A converted human, lizard, or monkey becomes an empty-handed Flood Combat and keeps their original name. Other infected animals become Flood Carriers. Gear drops on the floor, but human implants remain embedded; implants requiring human anatomy may be inert. A player-controlled converted unit has extra health.',
      },
      {
        label: 'Attacks',
        text: 'Your melee attacks damage targets but never infect them. Infection requires a Flood Infector attached to a dead human or animal. Infectors attack occupied mechs without infecting their pilots.',
      },
    ],
  },
  Carrier: {
    summary: 'Bring a swarm into a fight and rupture to release it.',
    entries: [
      {
        label: 'Release',
        text: 'Use Release Infectors to burst immediately. Attacking in melee or dying also bursts the carrier. Bursting destroys your carrier body.',
      },
      {
        label: 'Swarm',
        text: 'A burst releases 6 to 12 Flood Infectors onto nearby open tiles, along with a small Reactive Spines smoke cloud. If you control the carrier, you become one of those infectors; the others are AI-controlled.',
      },
      {
        label: 'AI behavior',
        text: 'An uncontrolled carrier bursts when it gets within three tiles of a visible target it is pursuing, before making melee contact.',
      },
      {
        label: 'After bursting',
        text: 'As an infector, alt-click a vent to crawl through it. Latch onto living hosts to damage them, or dead hosts to infect them. Other infectors cannot be taken over through the ghost spawner menu.',
      },
    ],
  },
  Constructor: {
    summary: 'Build the infestation on the floor beneath you.',
    entries: [
      {
        label: 'Infest Floor',
        text: 'Cover the floor you stand on with Flood growth every five seconds. Like xeno weeds, it spreads over nearby connected floors but cannot cross ordinary station walls or closed boundaries. Walking over the growth slows movement by 20%; Flood units slowly heal while standing on it.',
      },
      {
        label: 'Structures',
        text: 'Build a solid wall, a door, or a translucent membrane on your tile. Each structure has a 15-second cooldown; successful construction also has a shared two-second recovery. AI constructors spread Flood floors without building these structures.',
      },
      {
        label: 'Produce Infector',
        text: 'Bud off one AI Flood Infector every 45 seconds. Uncontrolled constructors also produce them over time.',
      },
      {
        label: 'Grow Spore Cluster',
        text: 'Place a cluster on your tile every 180 seconds. When a human passes through it, the cluster bursts after two seconds and releases four Flood Infectors. Too many nearby clusters block placement.',
      },
      {
        label: 'Become Overseer',
        text: 'Only one living overseer can exist at a time. After one dies, the hive must recover for four minutes before any constructor can become the new overseer.',
      },
      {
        label: 'Become Carrier',
        text: 'A player-controlled constructor can reshape into a Flood Carrier, keeping control of the new body. Releasing infectors from the carrier then places you into one of the infectors.',
      },
    ],
  },
  Overseer: {
    summary: 'Grow the nest and command nearby AI Flood units.',
    entries: [
      {
        label: 'Starting an outbreak',
        text: 'Enable Flood in your antagonist preferences and observe as a ghost to receive the midround offer. This opt-in works even if general ghost-role polls are off. When selected, you begin in a placement view at an existing Blob spawn point. Move around the station and press Spawn Overseer on a clear floor away from crew. That tile becomes biomass and you take control of the first Overseer. Only one Overseer can be active or choosing a spawn at a time.',
      },
      {
        label: 'Infest Floor',
        text: 'Cover the floor you stand on with Flood growth every five seconds, like a constructor.',
      },
      {
        label: 'Grow and Spread Biomass',
        text: 'Every 90 seconds, spread growth to up to three nearby floor tiles and grow a biomass spawner on your tile if placement limits allow it. Spawners release a Flood Carrier every 120 seconds. Visible growth shakes for ten seconds before spawning; crowding holds the timer. Flood and ghosts can see the countdown. Destroying a growth causes its rooted floor biomass to wither.',
      },
      {
        label: 'Hive population',
        text: 'AI Infectors and all other AI Flood have separate hive-wide limits of 30 each. Infected players and units changing form can still join. The status panel tracks both limits.',
      },
      {
        label: 'Create Flood units',
        text: 'Create a Flood Constructor every 180 seconds or one AI Flood Infector every 30 seconds. Both appear on your tile. Overseers cannot directly create Carriers; player-controlled Constructors can reshape into one, and biomass spawners produce them.',
      },
      {
        label: 'Overseer Mode',
        text: 'Stand on Flood-covered floor and toggle Overseer Mode. Your viewpoint can move across Flood biomass while your physical body remains in place and vulnerable. Other Flood players can see your marker.',
      },
      {
        label: 'Middle-click orders',
        text: 'In Overseer Mode, middle-click a living human within 15 tiles of your view to direct nearby AI Flood units, including infectors, to attack them. Middle-click a floor tile to rally those units there. Player-controlled units are unaffected.',
      },
      {
        label: 'Death',
        text: 'Your death shocks the hive for four minutes. Surviving Flood briefly stop, move more slowly, and lose Flood Chorus until a new overseer can emerge.',
      },
    ],
  },
};

export const AntagInfoFlood = () => {
  const { data } = useBackend<Data>();
  const {
    current_form,
    objectives = [],
    can_change_objective,
    hive_status,
  } = data;
  const [tab, setTab] = useState<GuideTab>(current_form || 'Overview');

  return (
    <Window width={720} height={620} theme="flood">
      <Window.Content>
        <Stack vertical fill>
          <Stack.Item>
            <Tabs fluid>
              {tabs.map((guideTab) => (
                <Tabs.Tab
                  key={guideTab}
                  selected={tab === guideTab}
                  onClick={() => setTab(guideTab)}
                >
                  {guideTab === current_form ? `${guideTab} (you)` : guideTab}
                </Tabs.Tab>
              ))}
            </Tabs>
          </Stack.Item>
          <Stack.Item grow>
            <Section
              fill
              scrollable
              title={tab === 'Overview' ? 'The Flood' : `Flood ${tab}`}
            >
              {tab === 'Overview' ? (
                <Stack vertical>
                  <Stack.Item>
                    Expand the infestation, protect corpses for your infectors,
                    and establish Flood biomass. You share Floodmind speech
                    nearby with :f, and Flood Chorus reaches every active Flood
                    player. All Flood can see in the dark.
                  </Stack.Item>
                  <Stack.Item>
                    <Section title="Flood Infectors">
                      Flood Infectors cannot be taken over from the ghost
                      spawner. They leap onto humans or animals and remain
                      buckled to them. Against living hosts, they deal 10 brute
                      every two seconds; the host can resist or the infector can
                      be killed to break the latch. Only a dead host can be
                      converted, after 12 seconds attached to the corpse. Their
                      swarms can merge, and an unlatched infector can reanimate
                      a fallen Flood Combat once. Dying infectors also release a
                      small Reactive Spines smoke cloud.
                    </Section>
                  </Stack.Item>
                  <Stack.Item>
                    <Section title="Biomass and fire">
                      Flood units heal slowly only while standing on
                      Flood-covered floor. Flood take double burn damage,
                      including fire. Biomass floors burn away easily from heat
                      and burn weapons; crew can also clear them with a welder,
                      by removing the floor, or by destroying their parent
                      growth. Growths release 3.5 moles of miasma every 10
                      seconds and 5.5 moles of BZ every 30 seconds. Human
                      implants remain inside converted Flood Combat. Sharp
                      weapons can carve apart fallen Flood.
                    </Section>
                  </Stack.Item>
                  <Stack.Item>
                    <ObjectivePrintout
                      objectives={objectives}
                      objectiveFollowup={
                        <ReplaceObjectivesButton
                          can_change_objective={can_change_objective}
                          button_title="Change Objective"
                          button_colour="yellow"
                        />
                      }
                    />
                  </Stack.Item>
                </Stack>
              ) : (
                <Stack vertical>
                  <Stack.Item>{guides[tab].summary}</Stack.Item>
                  {tab === 'Overseer' &&
                    current_form === 'Overseer' &&
                    hive_status && (
                      <Stack.Item>
                        <Section title="Hive Status">
                          <LabeledList>
                            <LabeledList.Item label="Mob growths">
                              {hive_status.growths}
                            </LabeledList.Item>
                            <LabeledList.Item label="Living Flood">
                              {hive_status.living_units}
                            </LabeledList.Item>
                            <LabeledList.Item label="Other AI Flood">
                              {hive_status.ai_units} / {hive_status.ai_cap}
                            </LabeledList.Item>
                            <LabeledList.Item label="AI Infectors">
                              {hive_status.ai_infestors} /{' '}
                              {hive_status.ai_infestor_cap}
                            </LabeledList.Item>
                          </LabeledList>
                        </Section>
                      </Stack.Item>
                    )}
                  <Stack.Item>
                    <LabeledList>
                      {guides[tab].entries.map((entry) => (
                        <LabeledList.Item key={entry.label} label={entry.label}>
                          {entry.text}
                        </LabeledList.Item>
                      ))}
                    </LabeledList>
                  </Stack.Item>
                </Stack>
              )}
            </Section>
          </Stack.Item>
        </Stack>
      </Window.Content>
    </Window>
  );
};
