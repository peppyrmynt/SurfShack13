import { useEffect, useRef, useState } from 'react';
import {
  Box,
  Button,
  DmIcon,
  Icon,
  NoticeBox,
  ProgressBar,
  Section,
  Stack,
  Tabs,
} from 'tgui-core/components';
import { BooleanLike } from 'tgui-core/react';

import { useBackend } from '../backend';
import { NtosWindow } from '../layouts';

type Quantity = '1' | '5' | 'max';
type Quote = { count: number; total: number };

type Upgrade = {
  id: string;
  name: string;
  level: number;
  max_level: number;
  cost: number;
  discovered: BooleanLike;
  click_bonus: number;
  next_gain: number;
  retrofit_multiplier: number;
  allowed: BooleanLike;
  one: Quote;
  five: Quote;
  max: Quote;
};

type Perk = {
  id: string;
  name: string;
  description: string;
  level: number;
  max_level: number;
  cost: number;
};

type Challenge = {
  id: string;
  name: string;
  description: string;
  goal: number;
  reward: number;
  completed: BooleanLike;
  can_start: BooleanLike;
};

type Achievement = {
  id: string;
  name: string;
  description: string;
  unlocked: BooleanLike;
  progress?: { current: number; target: number };
};

type Hunt = {
  id: string;
  name: string;
  stages: number;
  armor: number;
  counter_heal?: number;
  health: number;
};

const productionMessages = {
  active: 'Automation operating normally.',
  mining: 'Your only working mech is mining on Lavaland.',
  saving: 'Automation paused while saving.',
  storage: 'Automation paused in a locker or without a valid location.',
  capacity: 'Punch storage full. Requisition equipment to resume.',
  manual_drill: 'Automation disabled by the manual-only drill.',
  no_equipment: 'No automated mechs. Requisition a training rig.',
  remote: 'Away from station and Lavaland: 50% automation.',
  low_power: 'Delamination drill: reduced automation output.',
  overclock: 'Emergency overclock: +50% automation.',
} as const;

type Data = {
  syndicate: BooleanLike;
  takeover?: {
    hits: number;
    goal: number;
    seconds?: number;
    prompt?: string;
    commands?: string[];
    expired?: BooleanLike;
  };
  available: BooleanLike;
  message?: string;
  balance: number;
  balance_cap: number;
  per_click: number;
  critical_chance: number;
  mining_id?: string;
  mining_seconds?: number;
  mining_result?: number;
  golden_seconds?: number;
  peel_seconds?: number;
  clown_seconds?: number;
  taunt?: string;
  critical_id?: number;
  critical_points?: number;
  boxing_bonus: BooleanLike;
  anomaly_seconds?: number;
  anomaly_reward?: number;
  hunt_bonus: number;
  gaming_level: string;
  gaming_bonus: number;
  pwr_game_bonus: number;
  saving: BooleanLike;
  doubloons_per_prestige: number;
  account_doubloons?: number;
  pending_doubloons: number;
  per_second: number;
  base_per_second: number;
  overclock_charge: number;
  overclock_charge_target: number;
  overclock_active_seconds: number;
  overclock_cooldown_seconds: number;
  can_overclock: BooleanLike;
  hunts: Hunt[];
  hunt_wins: number;
  hunt_duration: number;
  hunt_seconds: number;
  hunt_expired: BooleanLike;
  hunt_stage: number;
  hunt_armor: number;
  hunt_health: number;
  can_hunt: BooleanLike;
  production_multiplier: number;
  production_status: keyof typeof productionMessages;
  can_punch: BooleanLike;
  manual_clicks_remaining: number;
  manual_click_limit: number;
  run_earned: number;
  run_earned_millions: number;
  normal_earned_millions: number;
  normal_earned_remainder: number;
  run_clicks: number;
  lifetime_earned: number;
  lifetime_clicks: number;
  stat_cap: number;
  prestige_rank: number;
  max_rank: number;
  prestige_target: number;
  prestige_reward: number;
  prestige_waiting_for_round_end: BooleanLike;
  cores: number;
  challenge_id: string;
  upgrades: Upgrade[];
  perks: Perk[];
  challenges: Challenge[];
  achievements: Achievement[];
};

const tabs = ['Robotics', 'Hunts', 'Prestige', 'Drills', 'Records'] as const;
type Tab = (typeof tabs)[number];

const format = (value: number) => value.toLocaleString();

// Appearance follows the saved prestige rank. A pilot can pick an earlier
// unlock for this window without adding cosmetic settings to their SQL row.
const bagStyles = [
  { rank: 0, id: 'standard', label: 'Standard' },
  { rank: 1, id: 'bronze', label: 'Bronze' },
  { rank: 5, id: 'silver', label: 'Silver' },
  { rank: 10, id: 'gold', label: 'Gold' },
  { rank: 30, id: 'plasma', label: 'Plasma' },
  { rank: 40, id: 'bluespace', label: 'Bluespace' },
  { rank: 50, id: 'supermatter', label: 'Super Matter' },
  { rank: 100, id: 'rainbow', label: 'Rainbow' },
];
const panels = [
  { rank: 0, id: 'default', label: 'PDA' },
  { rank: 20, id: 'syndicate', label: 'Syndicate' },
  { rank: 75, id: 'centcom', label: 'CentCom' },
];

function unlockedStyle(styles: typeof bagStyles, rank: number, choice: string) {
  const unlocked = styles.filter((entry) => entry.rank <= rank);
  return (
    unlocked.find((entry) => entry.id === choice) ||
    unlocked[unlocked.length - 1]
  );
}

function Appearance(props: {
  bag: string;
  panel: string;
  setBag: (choice: string) => void;
  setPanel: (choice: string) => void;
}) {
  const { data, act } = useBackend<Data>();
  const rank = data.prestige_rank;
  return (
    <Section title="Prestige cosmetics">
      {[
        {
          name: 'Punching bag',
          choices: bagStyles,
          selected: props.bag,
          select: props.setBag,
        },
        {
          name: 'Interface',
          choices: panels,
          selected: props.panel,
          select: props.setPanel,
        },
      ].map((group) => (
        <Box key={group.name} mb={1}>
          <Box mb={0.5} bold>
            {group.name}
          </Box>
          {group.choices.map((choice) => (
            <Button
              key={choice.id}
              disabled={choice.rank > rank}
              selected={group.selected === choice.id}
              icon={choice.rank > rank ? 'lock' : undefined}
              onClick={() => {
                group.select(choice.id);
                act('button_sound');
              }}
            >
              {choice.label}
              {choice.rank > rank && ' · ' + choice.rank}
            </Button>
          ))}
        </Box>
      ))}
      <Box color="label" fontSize="11px">
        Unlocks are permanent. This window starts with your highest unlocks.
        {rank < 100 && ' Rank 100 also earns the title Chappy’s Nemesis.'}
      </Box>
    </Section>
  );
}

const formatCores = (value: number) =>
  format(value) + ' Super Matter Core' + (value === 1 ? '' : 's');

// These stable equipment IDs are shared with the existing save format.
// Use Surf Shack's actual in-game exosuit sprites for the simulator.
const mechStates: Record<string, string> = {
  loader: 'ripley',
  conveyor: 'clarke',
  fabricator: 'gygax',
  depot: 'durand',
  phazon: 'phazon',
  marauder: 'marauder',
  mauler: 'mauler',
};

function EquipmentSprite(props: { id: string; size?: number }) {
  const { id, size = 40 } = props;
  const manipulator = id === 'gloves';
  return (
    <DmIcon
      icon={
        manipulator
          ? 'icons/mob/rideables/mech_construct.dmi'
          : 'icons/mob/rideables/mecha.dmi'
      }
      icon_state={manipulator ? 'ripley_l_arm' : mechStates[id] || 'ripley'}
      width={size + 'px'}
      height={size + 'px'}
      fallback={<Icon name="robot" color="average" size={2} />}
    />
  );
}

// Station stock parts, machines and equipment for the R&D and drill pages.
const stationSprites: Record<string, { icon: string; state: string }> = {
  actuators: { icon: 'icons/obj/devices/stock_parts.dmi', state: 'pico_servo' },
  copilot: { icon: 'icons/obj/devices/assemblies.dmi', state: 'posibrain' },
  logistics: { icon: 'icons/obj/storage/crates.dmi', state: 'crate' },
  launch_kit: { icon: 'icons/obj/machines/lathes.dmi', state: 'autolathe' },
  bare_fists: { icon: 'icons/obj/clothing/under/color.dmi', state: 'jumpsuit' },
  autopilot: { icon: 'icons/mob/silicon/ai.dmi', state: 'ai-empty' },
  low_power: {
    icon: 'icons/obj/machines/engine/supermatter.dmi',
    state: 'sm_shard',
  },
  cargo_embargo: { icon: 'icons/obj/storage/crates.dmi', state: 'crate' },
  limited_taps: { icon: 'icons/obj/weapons/grenade.dmi', state: 'emp' },
  syndicate_test: { icon: 'icons/mob/rideables/mecha.dmi', state: 'mauler' },
  revenge: { icon: 'icons/obj/fluff/gym_equipment.dmi', state: 'punchingbag' },
  peel: {
    icon: 'icons/obj/service/hydroponics/harvest.dmi',
    state: 'banana_peel',
  },
  anomaly: {
    icon: 'icons/obj/weapons/guns/projectiles.dmi',
    state: 'bluespace',
  },
  goliath: {
    icon: 'icons/mob/simple/lavaland/lavaland_monsters_wide.dmi',
    state: 'goliath',
  },
  ash_drake: {
    icon: 'icons/mob/simple/lavaland/96x96megafauna.dmi',
    state: 'dragon',
  },
  colossus: {
    icon: 'icons/mob/simple/lavaland/96x96megafauna.dmi',
    state: 'eva',
  },
  bubblegum: {
    icon: 'icons/mob/simple/lavaland/96x96megafauna.dmi',
    state: 'bubblegum',
  },
};

function StationSprite(props: { id: string; size?: number }) {
  const sprite = stationSprites[props.id];
  const size = props.size || 40;
  if (!sprite) {
    return <Icon name="wrench" color="label" size={2} />;
  }
  return (
    <DmIcon
      icon={sprite.icon}
      icon_state={sprite.state}
      width={size + 'px'}
      height={
        (props.id === 'goliath' ? Math.round((size * 32) / 54) : size) + 'px'
      }
      fallback={<Icon name="wrench" color="label" size={2} />}
    />
  );
}

function HuntStatus(props: { target: Hunt }) {
  const { target } = props;
  const { act, data } = useBackend<Data>();
  const {
    hunt_armor,
    hunt_health,
    hunt_seconds,
    hunt_stage,
    saving,
    production_multiplier,
    balance,
    balance_cap,
  } = data;
  return (
    <Stack align="center" mt={1}>
      <Stack.Item>
        <StationSprite id={target.id} size={56} />
      </Stack.Item>
      <Stack.Item grow>
        <Stack align="center" mb={0.5}>
          <Stack.Item grow bold>
            {target.name} · {hunt_stage}/{target.stages}
          </Stack.Item>
          <Stack.Item color={hunt_seconds <= 10 ? 'bad' : 'average'} bold>
            <Icon name="stopwatch" /> {hunt_seconds}s
          </Stack.Item>
          <Stack.Item>
            <Button
              icon="flag"
              color="transparent"
              disabled={!!saving}
              onClick={() => act('retreat')}
            >
              Retreat
            </Button>
          </Stack.Item>
        </Stack>
        {!!target.counter_heal && (
          <Box color={hunt_armor ? 'average' : 'bad'} bold>
            {hunt_armor
              ? 'Break the armour, then stop punching!'
              : 'Hands off! Each punch heals Chappy by ' +
                format(target.counter_heal) +
                ' HP.'}
          </Box>
        )}
        {hunt_armor > 0 ? (
          <ProgressBar value={hunt_armor / target.armor} color="average">
            Break armour · {hunt_armor} manual hits left
          </ProgressBar>
        ) : (
          <ProgressBar value={hunt_health / target.health} color="bad">
            {production_multiplier && balance < balance_cap
              ? 'Mechs attacking'
              : 'Mechs paused'}{' '}
            · {format(hunt_health)} HP
          </ProgressBar>
        )}
      </Stack.Item>
    </Stack>
  );
}

function HuntBoard() {
  const { act, data } = useBackend<Data>();
  const {
    hunts,
    hunt_wins,
    hunt_duration,
    hunt_seconds,
    hunt_expired,
    can_hunt,
    manual_clicks_remaining,
    challenge_id,
    per_second,
    production_multiplier,
    balance,
    balance_cap,
  } = data;
  const target = hunts[hunt_wins];
  const revenge = !!target?.counter_heal;
  const requiredHits = target ? target.stages * target.armor : 0;
  const minimumRate = target
    ? Math.ceil((target.stages * target.health) / hunt_duration)
    : 0;
  return (
    <Section
      title={revenge ? "Chappy's Revenge" : 'Lavaland hunts'}
      buttons={
        !challenge_id && (
          <Box color="good">+{data.hunt_bonus}/click this shift</Box>
        )
      }
    >
      <Box color="label" mb={1}>
        {revenge
          ? 'Chappy fights back! After breaking each plate, let your mechs attack. Extra punches heal Chappy. Win a permanent medal.'
          : 'Break armour manually, then let your mechs attack. Each Lavaland win gives +1 per click this shift and a permanent medal.'}
      </Box>
      {!target ? (
        <NoticeBox success>
          All Lavaland bosses and Chappy defeated this shift.
        </NoticeBox>
      ) : challenge_id ? (
        <NoticeBox>Return to normal training to hunt.</NoticeBox>
      ) : (
        hunt_seconds === 0 && (
          <>
            {!!hunt_expired && (
              <NoticeBox>Time ran out. You can retry for free.</NoticeBox>
            )}
            {data.mining_id ? (
              <Box color="average">Wait for your mining mech to return.</Box>
            ) : manual_clicks_remaining < requiredHits ? (
              <Box color="average">
                You need {requiredHits} manual hits left this shift.
              </Box>
            ) : balance >= balance_cap ? (
              <Box color="average">
                Spend punches to make room for hunt damage.
              </Box>
            ) : !production_multiplier ? (
              <Box color="average">Leave storage to start a hunt.</Box>
            ) : !per_second ? (
              <Box color="average">Buy an automated mech to start.</Box>
            ) : per_second <= minimumRate ? (
              <Box color="average">
                Aim above {format(minimumRate)}/sec to leave time for armour.
              </Box>
            ) : null}
            <Button
              fluid
              mt={1}
              color="average"
              icon="crosshairs"
              disabled={!can_hunt}
              onClick={() => act('start_hunt')}
            >
              Hunt {target.name} · {hunt_duration}s
            </Button>
          </>
        )
      )}
      {hunts.map((hunt, index) =>
        hunt.counter_heal && index > hunt_wins ? null : (
          <Stack key={hunt.id} align="center" mt={1}>
            <Stack.Item width="56px" textAlign="center">
              <StationSprite id={hunt.id} size={52} />
            </Stack.Item>
            <Stack.Item grow>
              <Box bold color={index === hunt_wins ? 'average' : undefined}>
                {hunt.name}
              </Box>
              <Box color="label">
                {hunt.stages} {hunt.stages === 1 ? 'stage' : 'stages'} ·{' '}
                {hunt.armor} hits + {format(hunt.health)} HP each
              </Box>
            </Stack.Item>
            <Stack.Item>
              <Icon
                name={
                  index < hunt_wins
                    ? 'trophy'
                    : index === hunt_wins
                      ? 'crosshairs'
                      : 'lock'
                }
                color={
                  index < hunt_wins
                    ? 'good'
                    : index === hunt_wins
                      ? 'average'
                      : 'label'
                }
              />
            </Stack.Item>
          </Stack>
        ),
      )}
    </Section>
  );
}

// Compare the next single level, including unaffordable mechs worth saving for.
function bestMech(upgrades: Upgrade[]) {
  let best: Upgrade | undefined;
  for (const mech of upgrades) {
    if (!mech.allowed || !mech.next_gain || mech.level >= mech.max_level) {
      continue;
    }
    if (!best || mech.cost / mech.next_gain < best.cost / best.next_gain) {
      best = mech;
    }
  }
  return best;
}

function SuperMatterSprite(props: { size?: number }) {
  const { size = 24 } = props;
  return (
    <DmIcon
      icon="icons/obj/machines/engine/supermatter.dmi"
      icon_state="sm_shard"
      width={size + 'px'}
      height={size + 'px'}
      fallback={<Icon name="radiation" color="average" />}
    />
  );
}

// Button.Confirm normally fires its callback only on the second click.
// Play the typing sound on the first click too without submitting the action.
function TypingConfirm({
  onClick,
  confirmContent,
  content,
  ...props
}: {
  onClick: () => void;
  confirmContent: string;
  content: string;
  color?: string;
  icon?: string;
  fluid?: boolean;
  disabled?: boolean;
}) {
  const { act } = useBackend<Data>();
  const [confirming, setConfirming] = useState(false);
  return (
    <Button
      {...props}
      color={confirming ? 'bad' : props.color}
      content={confirming ? confirmContent : content}
      onBlur={() => setConfirming(false)}
      onClick={() => {
        if (confirming) {
          setConfirming(false);
          onClick();
        } else {
          setConfirming(true);
          act('button_sound');
        }
      }}
    />
  );
}

function Overclock() {
  const { act, data } = useBackend<Data>();
  const {
    overclock_charge,
    overclock_charge_target,
    overclock_active_seconds,
    overclock_cooldown_seconds,
    can_overclock,
  } = data;
  return (
    <Box mt={2}>
      <Stack align="center">
        <Stack.Item grow>
          <Box bold color={overclock_active_seconds ? 'good' : 'label'}>
            Emergency overclock
          </Box>
          <ProgressBar
            value={overclock_charge / overclock_charge_target}
            color={
              overclock_charge === overclock_charge_target ? 'good' : 'average'
            }
          >
            {overclock_charge}/{overclock_charge_target} manual punches
          </ProgressBar>
        </Stack.Item>
        <Stack.Item>
          <Button
            icon="bolt"
            color="average"
            disabled={!can_overclock}
            onClick={() => act('overclock')}
          >
            {overclock_active_seconds
              ? `Active: ${overclock_active_seconds}s`
              : overclock_cooldown_seconds
                ? `Cooldown: ${overclock_cooldown_seconds}s`
                : 'Overclock'}
          </Button>
        </Stack.Item>
      </Stack>
      <Box color="label" fontSize="11px">
        +50% automation for 30s; 120s cooldown. Requires a powered rig.
      </Box>
    </Box>
  );
}

// Estimate the next single purchase using the location-adjusted rate,
// including only the seconds remaining on the current overclock.
function timeToBuy(cost: number, data: Data) {
  const remaining = cost - data.balance;
  if (remaining <= 0) {
    return null;
  }
  if (cost > data.balance_cap) {
    return 'Above wallet cap';
  }
  const { per_second, base_per_second, overclock_active_seconds } = data;
  if (per_second <= 0 || base_per_second <= 0) {
    return 'Need ' + format(remaining) + ' more';
  }
  const boosted = Math.min(remaining / per_second, overclock_active_seconds);
  const seconds = Math.ceil(
    boosted + Math.max(0, remaining - boosted * per_second) / base_per_second,
  );
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  const duration = hours
    ? hours + 'h ' + minutes + 'm'
    : minutes
      ? minutes + 'm ' + (seconds % 60) + 's'
      : seconds + 's';
  return 'Next level in ~' + duration;
}

function Requisitions(props: {
  quantity: Quantity;
  setQuantity: (quantity: Quantity) => void;
}) {
  const { act, data } = useBackend<Data>();
  const { balance, upgrades, saving } = data;
  const { quantity, setQuantity } = props;
  const recommended = bestMech(upgrades);
  return (
    <Section
      title="Cargo requisitions · Robotics"
      buttons={(['1', '5', 'max'] as const).map((amount) => (
        <Button
          key={amount}
          selected={quantity === amount}
          onClick={() => {
            setQuantity(amount);
            act('button_sound');
          }}
        >
          {amount === 'max' ? 'Max' : '×' + amount}
        </Button>
      ))}
    >
      {!data.challenge_id &&
        !data.hunt_seconds &&
        !data.mining_id &&
        upgrades.some((item) => item.level && !item.click_bonus) && (
          <Box mb={1} color="label">
            Lavaland expedition · Send one mech away for 60s of live training.
            60% chance to recover double its lost output, otherwise nothing.
          </Box>
        )}
      {!!recommended && (
        <Box mb={1} color="good">
          Best value: {recommended.name}
          {recommended.cost > balance
            ? ' · Save ' + format(recommended.cost - balance) + ' more'
            : ' · ' + format(recommended.cost) + ' for one'}
        </Box>
      )}
      <Box color="label" mb={1} fontSize="11px">
        Ripley and Clarke retrofits: ×2 at Lv 5, ×3 at 10, ×4 at 15. Rates
        exclude overclock and location.
      </Box>
      <Stack vertical>
        {upgrades.map((upgrade) => {
          const maxed = upgrade.level >= upgrade.max_level;
          const eta =
            !maxed && !!upgrade.allowed && timeToBuy(upgrade.cost, data);
          const quote =
            quantity === '1'
              ? upgrade.one
              : quantity === '5'
                ? upgrade.five
                : upgrade.max;
          return (
            <Stack.Item key={upgrade.id}>
              <Stack align="center">
                <Stack.Item>
                  <EquipmentSprite id={upgrade.id} />
                </Stack.Item>
                <Stack.Item grow>
                  <Box bold>
                    {recommended === upgrade && (
                      <Icon name="star" color="good" />
                    )}{' '}
                    {upgrade.name}
                  </Box>
                  <Box color="label">
                    Lv {upgrade.level}/{upgrade.max_level}
                    {!maxed &&
                      !!upgrade.allowed &&
                      (upgrade.click_bonus
                        ? ' · +' + upgrade.click_bonus + '/click base'
                        : ' · Next +' + format(upgrade.next_gain) + '/sec')}
                    {upgrade.retrofit_multiplier > 1 && (
                      <Box inline color="good">
                        {' '}
                        · ×{upgrade.retrofit_multiplier}
                      </Box>
                    )}
                  </Box>
                  {!!upgrade.level &&
                    !upgrade.click_bonus &&
                    !data.challenge_id &&
                    !data.hunt_seconds &&
                    !data.mining_id && (
                      <Button
                        icon="mountain"
                        disabled={
                          !!saving ||
                          !data.production_multiplier ||
                          balance >= data.balance_cap
                        }
                        onClick={() => act('mine', { upgrade: upgrade.id })}
                      >
                        Send one mining
                      </Button>
                    )}
                  {eta && (
                    <Box color="average" fontSize="11px">
                      {eta}
                    </Box>
                  )}
                </Stack.Item>
                <Stack.Item>
                  <Button
                    icon="cart-plus"
                    disabled={
                      !!saving || !upgrade.allowed || maxed || !quote.count
                    }
                    onClick={() =>
                      act('buy', { upgrade: upgrade.id, quantity })
                    }
                  >
                    {!upgrade.allowed
                      ? 'Restricted'
                      : maxed
                        ? 'MAX'
                        : quote.count
                          ? format(quote.total) +
                            (quantity === '1' ? '' : ' ×' + quote.count)
                          : format(upgrade.cost)}
                  </Button>
                </Stack.Item>
              </Stack>
            </Stack.Item>
          );
        })}
      </Stack>
    </Section>
  );
}

function PrestigePanel(props: { earned: number }) {
  const { act, data } = useBackend<Data>();
  const {
    saving,
    doubloons_per_prestige,
    prestige_rank,
    max_rank,
    prestige_target,
    prestige_reward,
    prestige_waiting_for_round_end,
    cores,
    perks,
    challenge_id,
    hunt_seconds,
    normal_earned_millions,
    normal_earned_remainder,
  } = data;
  const challenge = !!challenge_id;
  const currentHunt = hunt_seconds > 0;
  const run_earned = challenge
    ? normal_earned_millions * 1_000_000 + normal_earned_remainder
    : props.earned;
  return (
    <>
      <Section title="Super Matter Core synthesis">
        <Box bold>
          Prestige rank {prestige_rank}/{max_rank}
        </Box>
        <Box color="label" mb={1}>
          +{prestige_rank * 5}% base output in normal training (rounded down).
          Synthesize one Super Matter Core per {format(prestige_target)}{' '}
          generated punches.
        </Box>
        <ProgressBar value={Math.min(1, run_earned / prestige_target)}>
          {format(run_earned)} / {format(prestige_target)}
        </ProgressBar>
        <Box color="good" bold mt={1}>
          {doubloons_per_prestige} account Doubloons per prestige, paid at round
          end.
        </Box>
        <Stack align="center" mt={1}>
          <Stack.Item>
            <SuperMatterSprite size={44} />
          </Stack.Item>
          <Stack.Item grow>
            Reset punches and equipment. Start with one Ripley plus any starter
            kit. Keep cores, R&D, records and drills.
          </Stack.Item>
        </Stack>
        <TypingConfirm
          fluid
          color="average"
          icon="rotate"
          disabled={!!saving || !prestige_reward || !!challenge}
          content={
            prestige_reward
              ? 'Prestige for ' +
                formatCores(prestige_reward) +
                ' + ' +
                doubloons_per_prestige +
                ' Doubloons'
              : 'Prestige unavailable'
          }
          confirmContent="Recycle the main simulation?"
          onClick={() => act('prestige')}
        />
        {!!challenge && (
          <Box color="label">Return to normal training to prestige.</Box>
        )}
        {!!currentHunt && (
          <Box color="label">Finish the hunt or retreat to prestige.</Box>
        )}
        {!!prestige_waiting_for_round_end && (
          <NoticeBox>
            Previous shift rewards are awaiting round-end settlement. Prestige
            will unlock after they are settled.
          </NoticeBox>
        )}
      </Section>
      <Section title={'NT research & development · ' + formatCores(cores)}>
        <Stack vertical>
          {perks.map((perk) => (
            <Stack.Item key={perk.id}>
              <Stack align="center">
                <Stack.Item>
                  <StationSprite id={perk.id} />
                </Stack.Item>
                <Stack.Item grow>
                  <Box bold>
                    {perk.name} ({perk.level}/{perk.max_level})
                  </Box>
                  <Box color="label">{perk.description}</Box>
                </Stack.Item>
                <Stack.Item>
                  <Button
                    disabled={
                      !!saving ||
                      !!challenge ||
                      perk.level >= perk.max_level ||
                      cores < perk.cost
                    }
                    onClick={() => act('buy_perk', { perk: perk.id })}
                  >
                    {perk.level >= perk.max_level
                      ? 'MAX'
                      : formatCores(perk.cost)}
                  </Button>
                </Stack.Item>
              </Stack>
            </Stack.Item>
          ))}
        </Stack>
        <Box color="label" mt={1}>
          R&D upgrades are disabled during certification drills.
        </Box>
      </Section>
    </>
  );
}

const trainingTips = [
  'Requisition a Ripley to begin automatic punching.',
  'Pwr Game grants +1 manual punch while it is in your system.',
  'Improve your Gaming skill to punch harder outside drills.',
  'Keep your powered PDA on your person to earn automatic punches.',
  'Automation stops in lockers. Even Nanotrasen cannot punch through them.',
  'Station and Lavaland provide full output. Other z-levels halve it.',
  'Charge emergency overclock with 100 manual punches.',
  'Crack a Lavaland target’s armour manually before your fleet can damage it.',
  'Prestige Doubloons are paid at the end of the shift, not immediately.',
  'Industrial mechs receive free retrofits every five equipment levels.',
];

function TrainingTip() {
  const [tip, setTip] = useState(() =>
    Math.floor(Math.random() * trainingTips.length),
  );
  useEffect(() => {
    const timer = setInterval(() => {
      setTip(
        (previous) =>
          (previous +
            1 +
            Math.floor(Math.random() * (trainingTips.length - 1))) %
          trainingTips.length,
      );
    }, 30000);
    return () => clearInterval(timer);
  }, []);
  return (
    <Box mt={1} color="label" fontSize="11px">
      <Box inline bold>
        NT Training Tip:{' '}
      </Box>
      {trainingTips[tip]}
    </Box>
  );
}

const punchMilestones = [100, 1000, 10000, 100000, 1000000, 10000000];

function PunchMilestone(props: { earned: number }) {
  const previous = useRef(props.earned);
  const [milestone, setMilestone] = useState(0);
  useEffect(() => {
    // Announce the highest newly crossed milestone, never replay old saves.
    for (let i = punchMilestones.length - 1; i >= 0; i--) {
      const threshold = punchMilestones[i];
      if (previous.current < threshold && props.earned >= threshold) {
        setMilestone(threshold);
        break;
      }
    }
    previous.current = Math.max(previous.current, props.earned);
  }, [props.earned]);
  useEffect(() => {
    if (!milestone) {
      return;
    }
    const timer = setTimeout(() => setMilestone(0), 4000);
    return () => clearTimeout(timer);
  }, [milestone]);
  if (!milestone) {
    return null;
  }
  return (
    <NoticeBox success>
      <Icon name="trophy" /> Milestone! {format(milestone)} lifetime punches!
    </NoticeBox>
  );
}

function TrainingControls(props: {
  bag: string;
  revenge: boolean;
  target?: Hunt;
}) {
  const { act, data } = useBackend<Data>();
  const {
    balance,
    balance_cap,
    per_click,
    critical_chance,
    gaming_level,
    gaming_bonus,
    pwr_game_bonus,
    saving,
    account_doubloons,
    per_second,
    production_status,
    can_punch,
    manual_clicks_remaining,
    manual_click_limit,
    cores,
    upgrades,
  } = data;
  const [punchFrame, setPunchFrame] = useState(0);
  const punchTimer = useRef<ReturnType<typeof setInterval> | undefined>(
    undefined,
  );
  useEffect(() => () => clearInterval(punchTimer.current), []);
  const punch = () => {
    // The in-world gym equipment animation has 11 frames, each 1 decisecond.
    act('punch');
    // Rapid punches must not keep restarting the first animation frame.
    if (punchTimer.current !== undefined) {
      return;
    }
    setPunchFrame(1);
    let frame = 1;
    punchTimer.current = setInterval(() => {
      frame++;
      if (frame > 11) {
        clearInterval(punchTimer.current);
        punchTimer.current = undefined;
        setPunchFrame(0);
      } else {
        setPunchFrame(frame);
      }
    }, 100);
  };
  const targetName = data.syndicate ? 'NT Officer' : 'Chappy';
  const activeMech = [...upgrades]
    .reverse()
    .find((upgrade) => upgrade.level > 0);
  return (
    <>
      <Stack align="center">
        <Stack.Item>
          <Stack vertical align="center">
            <Stack.Item>
              <Stack align="center">
                <Stack.Item>
                  <EquipmentSprite id={activeMech?.id || 'gloves'} size={52} />
                </Stack.Item>
                <Stack.Item>
                  <Icon name="arrow-right" color="label" />
                </Stack.Item>
                <Stack.Item>
                  <Box position="relative">
                    <div
                      className={
                        'Chappy__bag Chappy__bag--' +
                        (data.golden_seconds
                          ? 'gold'
                          : data.syndicate
                            ? 'blacksite'
                            : props.bag)
                      }
                    >
                      <DmIcon
                        icon="icons/obj/fluff/gym_equipment.dmi"
                        icon_state={
                          punchFrame ? 'punchingbag-punch' : 'punchingbag'
                        }
                        frame={punchFrame || 1}
                        width="52px"
                        height="52px"
                        fallback={
                          <Icon name="bullseye" color="average" size={2} />
                        }
                      />
                      {!!data.syndicate && (
                        <div
                          className={
                            'Chappy__officer' +
                            (punchFrame ? ' Chappy__officer--hit' : '')
                          }
                        >
                          <DmIcon
                            icon="icons/mob/landmarks.dmi"
                            icon_state="Security Officer"
                            width="44px"
                            height="44px"
                          />
                        </div>
                      )}
                    </div>
                    {!!data.peel_seconds && (
                      <Box position="absolute" left="0" top="0">
                        <Button
                          color="yellow"
                          tooltip="Clown sabotage! Clear the peel for +25% automation for 30s."
                          disabled={!!saving || !per_second}
                          onClick={() => act('peel')}
                        >
                          <StationSprite id="peel" size={36} />
                        </Button>
                      </Box>
                    )}
                  </Box>
                </Stack.Item>
              </Stack>
            </Stack.Item>
            <Stack.Item>
              <Box color="label" fontSize="11px" textAlign="center">
                {activeMech?.name || 'Training manipulator'}
              </Box>
              <Box color="average" fontSize="11px" textAlign="center">
                {data.syndicate
                  ? 'Simulated NT Officer'
                  : props.revenge
                    ? 'HOSTILE: Chappy'
                    : 'Target: Chappy'}
              </Box>
            </Stack.Item>
          </Stack>
        </Stack.Item>
        <Stack.Item grow>
          <Box fontSize="26px" bold position="relative">
            {format(balance)}
            {!!data.critical_id && !!data.critical_points && (
              <span key={data.critical_id} className="Chappy__critical">
                CRITICAL! +{format(data.critical_points)}
              </span>
            )}
          </Box>
          <Box color="label">Punches · {format(per_second)}/sec</Box>
          <Box
            color={
              production_status === 'active' ||
              production_status === 'overclock'
                ? 'good'
                : 'average'
            }
            fontSize="11px"
          >
            {productionMessages[production_status]}
            {production_status === 'remote' &&
              data.challenge_id === 'low_power' &&
              ' Delamination penalty also applies.'}
          </Box>
          <Stack align="center">
            <Stack.Item>
              <SuperMatterSprite />
            </Stack.Item>
            <Stack.Item grow>
              <Box color="average">{formatCores(cores)}</Box>
            </Stack.Item>
          </Stack>
          <Box color="good">
            Account Doubloons:{' '}
            {typeof account_doubloons !== 'number'
              ? 'Unavailable'
              : format(account_doubloons)}
          </Box>
          <Box color="label">
            Gaming: {gaming_level} · +{gaming_bonus}/click
          </Box>
          {pwr_game_bonus > 0 && <Box color="good">Pwr Game: +1/click</Box>}
          {!!data.boxing_bonus && (
            <Box color="good">Boxing gloves: +1/click</Box>
          )}
          {!data.challenge_id && data.hunt_bonus > 0 && (
            <Box color="good">Hunt bonus: +{data.hunt_bonus}/click</Box>
          )}
        </Stack.Item>
      </Stack>
      {data.taunt && (
        <Box italic color="label">
          {targetName}: “{data.taunt}”
        </Box>
      )}
      {!!data.golden_seconds && (
        <Box color="yellow" bold>
          Golden {targetName} · ×3 manual punches · {data.golden_seconds}s
        </Box>
      )}
      {!!data.peel_seconds && (
        <Box color="yellow">
          Click the peel on {targetName} for +25% automation ·{' '}
          {data.peel_seconds}s
        </Box>
      )}
      {!!data.clown_seconds && (
        <Box color="good">HONK! +25% automation · {data.clown_seconds}s</Box>
      )}
      {data.mining_id && (
        <Box color="average">
          Mining · {upgrades.find((item) => item.id === data.mining_id)?.name} ·{' '}
          {data.mining_seconds}s left. Starting a drill or prestiging cancels
          the trip.
        </Box>
      )}
      {typeof data.mining_result === 'number' && (
        <Box color={data.mining_result ? 'good' : 'label'}>
          {data.mining_result
            ? 'Ore recovered! +' + format(data.mining_result) + ' punches.'
            : 'Mech returned empty-handed.'}
        </Box>
      )}
      {props.target && <HuntStatus target={props.target} />}
      <Button
        fluid
        mt={2}
        fontSize="18px"
        icon="hand-fist"
        disabled={!!saving || !can_punch || balance >= balance_cap}
        onClick={punch}
      >
        {can_punch
          ? 'Punch ' + targetName + ' (+' + format(per_click) + ')'
          : manual_clicks_remaining === 0
            ? 'Manual punch limit reached'
            : 'Manual controls disabled'}
      </Button>
      {!!can_punch && (
        <Box color="average" fontSize="11px" mt={1}>
          {critical_chance}% chance for double points
          {critical_chance > 5 && ' · Gamer +2%'}
        </Box>
      )}
      <Box color="label" mt={1}>
        Manual punches this shift:{' '}
        {format(manual_click_limit - manual_clicks_remaining)}/
        {format(manual_click_limit)} · Max 10/sec
      </Box>
      {!!data.anomaly_seconds && (
        <Button
          fluid
          mt={1}
          color="blue"
          disabled={!!saving || !data.anomaly_reward}
          onClick={() => act('claim_anomaly')}
        >
          <StationSprite id="anomaly" size={20} /> Bluespace anomaly ·{' '}
          {data.anomaly_reward
            ? '+' + format(data.anomaly_reward)
            : 'Automation paused'}{' '}
          · {data.anomaly_seconds}s
        </Button>
      )}
      {manual_clicks_remaining === 0 && (
        <NoticeBox>Manual punches reset next shift.</NoticeBox>
      )}
      <PunchMilestone earned={data.lifetime_earned} />
      <TrainingTip />
    </>
  );
}

function MechHangar() {
  const { data } = useBackend<Data>();
  const mechs = data.upgrades.filter((item) => !item.click_bonus);
  const found = mechs.filter((item) => item.discovered).length;
  return (
    <Section title={'Mech Hangar · ' + found + '/' + mechs.length}>
      <div className="Chappy__hangar">
        {mechs.map((mech) => (
          <div className="Chappy__bay" key={mech.id}>
            <div className={mech.discovered ? undefined : 'Chappy__silhouette'}>
              <EquipmentSprite id={mech.id} size={48} />
            </div>
            {mech.discovered ? mech.name : '???'}
          </div>
        ))}
      </div>
    </Section>
  );
}

function HostileTakeover() {
  const { act, data } = useBackend<Data>();
  const drill = data.takeover;
  if (!drill) {
    return null;
  }
  return (
    <Section title="Hostile Takeover" buttons={<Icon name="user-secret" />}>
      {drill.hits === drill.goal ? (
        <Box bold color="yellow">
          <Icon name="medal" /> Bridge seized · Syndicate Operative badge earned
          for this shift.
        </Box>
      ) : drill.seconds ? (
        <>
          <Box bold mb={1}>
            Order: {drill.prompt} · {drill.hits}/{drill.goal} · {drill.seconds}s
          </Box>
          {drill.commands?.map((command) => (
            <Button
              key={command}
              disabled={!!data.saving}
              onClick={() => act('takeover', { command })}
            >
              {command}
            </Button>
          ))}
          <Box color="label">A wrong order resets your streak.</Box>
        </>
      ) : (
        <>
          <Box mb={1}>
            Follow {drill.goal} simulated orders in a row within 20 seconds.
            Earn a shift-only badge. No cores or Doubloons.
          </Box>
          <Button
            disabled={!!data.saving}
            onClick={() => act('takeover', { command: 'start' })}
          >
            {drill.expired ? 'Time expired · Retry' : 'Begin takeover'}
          </Button>
        </>
      )}
    </Section>
  );
}

export function NtosChappyPuncher() {
  const { act, data } = useBackend<Data>();
  const [tab, setTab] = useState<Tab>('Robotics');
  const [quantity, setQuantity] = useState<Quantity>('1');
  const [bagChoice, setBagChoice] = useState('');
  const [panelChoice, setPanelChoice] = useState('');
  const {
    available,
    message,
    balance,
    balance_cap,
    saving,
    pending_doubloons,
    base_per_second,
    hunts,
    hunt_wins,
    hunt_seconds,
    run_earned: run_earned_remainder,
    run_earned_millions,
    run_clicks,
    lifetime_earned,
    lifetime_clicks,
    stat_cap,
    prestige_rank,
    max_rank,
    prestige_target,
    challenge_id,
    challenges,
    achievements,
  } = data;

  if (!available) {
    return (
      <NtosWindow width={440} height={650}>
        <NtosWindow.Content>
          <NoticeBox>{message}</NoticeBox>
        </NtosWindow.Content>
      </NtosWindow>
    );
  }

  const run_earned = run_earned_millions * 1_000_000 + run_earned_remainder;
  const punchesRemaining = Math.max(0, prestige_target - run_earned);
  const minutesUntilPrestige =
    base_per_second > 0
      ? Math.ceil(punchesRemaining / base_per_second / 60)
      : 0;
  const challenge = challenges.find((entry) => entry.id === challenge_id);
  const currentHunt = hunt_seconds > 0 ? hunts[hunt_wins] : undefined;
  const revenge = !!currentHunt?.counter_heal;
  const bag = unlockedStyle(bagStyles, prestige_rank, bagChoice);
  const panel = unlockedStyle(panels, prestige_rank, panelChoice);
  return (
    <NtosWindow width={440} height={650}>
      <NtosWindow.Content
        scrollable
        className={
          'Chappy Chappy--' +
          (data.syndicate ? 'emag' : revenge ? 'revenge' : panel.id)
        }
      >
        <Section
          title={
            data.syndicate
              ? 'Slappy Chappy: Syndicate Edition'
              : 'Slappy Chappy Autoclicker TM'
          }
          buttons={<Box color="label">Rank {prestige_rank}</Box>}
        >
          {prestige_rank >= 100 && (
            <Box className="Chappy__title">Chappy’s Nemesis</Box>
          )}
          <TrainingControls
            bag={bag.id}
            revenge={revenge}
            target={currentHunt}
          />
          {!challenge &&
            (tab === 'Robotics' || tab === 'Hunts' || !!currentHunt) && (
              <Overclock />
            )}
          {!!pending_doubloons && (
            <NoticeBox>
              {format(pending_doubloons)} Doubloons earned, payable at round
              end.
            </NoticeBox>
          )}
          {!challenge &&
            !currentHunt &&
            tab === 'Robotics' &&
            prestige_rank < max_rank && (
              <Box mt={1}>
                <Box color="label">Super Matter Core synthesis</Box>
                <ProgressBar value={Math.min(1, run_earned / prestige_target)}>
                  {format(run_earned)} / {format(prestige_target)}
                </ProgressBar>
                {punchesRemaining > 0 && (
                  <Box color="label" fontSize="11px">
                    {format(punchesRemaining)} to next rank
                    {punchesRemaining > balance_cap - balance
                      ? ' · Requisition equipment to keep earning'
                      : base_per_second > 0
                        ? ' · ~' +
                          format(minutesUntilPrestige) +
                          ' min at base automation'
                        : ''}
                  </Box>
                )}
              </Box>
            )}
          {!!challenge && (
            <Box mt={1}>
              <Box color="average">
                Drill: {challenge.name} · Main simulation paused
              </Box>
              <ProgressBar value={Math.min(1, run_earned / challenge.goal)}>
                {format(run_earned)} / {format(challenge.goal)}
              </ProgressBar>
              {challenge.id === 'limited_taps' && (
                <Box color="label">
                  {Math.max(0, 100 - run_clicks)} manual punches remaining
                </Box>
              )}
            </Box>
          )}
        </Section>
        <Tabs>
          {tabs.map((entry) => (
            <Tabs.Tab
              key={entry}
              selected={tab === entry}
              onClick={() => {
                setTab(entry);
                act('button_sound');
              }}
            >
              {entry}
            </Tabs.Tab>
          ))}
        </Tabs>
        {tab === 'Hunts' && <HuntBoard />}
        {tab === 'Robotics' && (
          <Requisitions quantity={quantity} setQuantity={setQuantity} />
        )}
        {tab === 'Prestige' && (
          <>
            <PrestigePanel earned={run_earned} />
            {data.syndicate ? (
              <Section title="Blacksite training bag">
                Officer decoy and blood-red display locked to this PDA. Standard
                cosmetics remain available on unmodified PDAs.
              </Section>
            ) : (
              <Appearance
                bag={bag.id}
                panel={panel.id}
                setBag={setBagChoice}
                setPanel={setPanelChoice}
              />
            )}
          </>
        )}
        {tab === 'Drills' && <HostileTakeover />}
        {tab === 'Drills' && (
          <Section title="CentCom certification drills">
            {!!currentHunt && (
              <NoticeBox>
                Finish the hunt or retreat to begin a drill.
              </NoticeBox>
            )}
            <Box color="label" mb={1}>
              Start a separate training run with special restrictions and earn a
              one-time Super Matter Core reward. Your main simulation is paused
              and restored on completion or abandonment.
            </Box>
            {challenge ? (
              <Section title={challenge.name}>
                <Stack align="center">
                  <Stack.Item>
                    <StationSprite id={challenge.id} />
                  </Stack.Item>
                  <Stack.Item grow>
                    <Box>{challenge.description}</Box>
                    <Box my={1}>Reward: {formatCores(challenge.reward)}</Box>
                  </Stack.Item>
                </Stack>
                <Button
                  fluid
                  color="good"
                  disabled={!!saving || run_earned < challenge.goal}
                  icon="check"
                  onClick={() => act('claim_challenge')}
                >
                  Claim reward and return
                </Button>
                <TypingConfirm
                  fluid
                  color="bad"
                  disabled={!!saving}
                  content="Abort drill"
                  confirmContent="Discard drill progress?"
                  onClick={() => act('abandon_challenge')}
                />
              </Section>
            ) : (
              challenges.map((entry) => (
                <Section key={entry.id} title={entry.name}>
                  <Stack align="center">
                    <Stack.Item>
                      <StationSprite id={entry.id} />
                    </Stack.Item>
                    <Stack.Item grow>
                      <Box>{entry.description}</Box>
                      <Box color="label" my={1}>
                        Generate {format(entry.goal)} punches ·{' '}
                        {formatCores(entry.reward)}
                      </Box>
                    </Stack.Item>
                  </Stack>
                  <TypingConfirm
                    fluid
                    disabled={!!saving || !entry.can_start}
                    color={entry.completed ? 'good' : undefined}
                    content={entry.completed ? 'Certified' : 'Begin drill'}
                    confirmContent="Pause the main simulation?"
                    onClick={() =>
                      act('start_challenge', { challenge: entry.id })
                    }
                  />
                </Section>
              ))
            )}
          </Section>
        )}
        {tab === 'Records' && (
          <>
            <MechHangar />
            <Section title="NT personnel training records">
              <Box>
                Lifetime punches generated: {format(lifetime_earned)}
                {lifetime_earned >= stat_cap ? '+' : ''}
              </Box>
              <Box>
                Lifetime manual clicks: {format(lifetime_clicks)}
                {lifetime_clicks >= stat_cap ? '+' : ''}
              </Box>
              <Box>
                Current run generated: {format(run_earned)}
                {run_earned >= 100_000_000 ? '+' : ''}
              </Box>
              <Box>Prestiges: {prestige_rank}</Box>
              <Box>
                Trials cleared:{' '}
                {challenges.filter((entry) => entry.completed).length}/
                {challenges.length}
              </Box>
            </Section>
            <Section
              title={
                'CentCom commendations · ' +
                achievements.filter((entry) => entry.unlocked).length +
                '/' +
                achievements.length
              }
            >
              <Stack vertical>
                {achievements.map((entry) => (
                  <Stack.Item key={entry.id}>
                    <Stack align="center">
                      <Stack.Item>
                        <Icon
                          name={entry.unlocked ? 'trophy' : 'lock'}
                          color={entry.unlocked ? 'good' : 'label'}
                        />
                      </Stack.Item>
                      <Stack.Item grow>
                        <Box bold>{entry.name}</Box>
                        <Box color="label">{entry.description}</Box>
                        {!entry.unlocked && !!entry.progress?.target && (
                          <ProgressBar
                            value={
                              entry.progress.current / entry.progress.target
                            }
                          >
                            {format(entry.progress.current)} /{' '}
                            {format(entry.progress.target)}
                          </ProgressBar>
                        )}
                      </Stack.Item>
                    </Stack>
                  </Stack.Item>
                ))}
              </Stack>
            </Section>
          </>
        )}
        <Box color="label" fontSize="11px">
          Training records are saved to your BYOND account in the NT database.
          Keep the powered PDA on your person during a shift to run automation.
          Offline time gives no punches. Prestige Doubloons are deposited at
          round end.
        </Box>
      </NtosWindow.Content>
    </NtosWindow>
  );
}
