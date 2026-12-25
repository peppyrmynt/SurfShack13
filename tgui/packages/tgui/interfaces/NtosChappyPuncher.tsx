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
  click_bonus: number;
  passive_bonus: number;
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
};

type Data = {
  available: BooleanLike;
  message?: string;
  balance: number;
  balance_cap: number;
  per_click: number;
  gaming_level: string;
  gaming_bonus: number;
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
  production_multiplier: number;
  can_punch: BooleanLike;
  manual_clicks_remaining: number;
  manual_click_limit: number;
  run_earned: number;
  run_earned_millions: number;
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

const tabs = ['Robotics', 'Prestige', 'Drills', 'Records'] as const;
type Tab = (typeof tabs)[number];

const format = (value: number) => value.toLocaleString();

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
};

function StationSprite(props: { id: string }) {
  const sprite = stationSprites[props.id];
  if (!sprite) {
    return <Icon name="wrench" color="label" size={2} />;
  }
  return (
    <DmIcon
      icon={sprite.icon}
      icon_state={sprite.state}
      width="40px"
      height="40px"
      fallback={<Icon name="wrench" color="label" size={2} />}
    />
  );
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

export function NtosChappyPuncher() {
  const { act, data } = useBackend<Data>();
  const [tab, setTab] = useState<Tab>('Robotics');
  const [quantity, setQuantity] = useState<Quantity>('1');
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
  const {
    available,
    message,
    balance,
    balance_cap,
    per_click,
    gaming_level,
    gaming_bonus,
    saving,
    doubloons_per_prestige,
    account_doubloons,
    pending_doubloons,
    per_second,
    base_per_second,
    overclock_charge,
    overclock_charge_target,
    overclock_active_seconds,
    overclock_cooldown_seconds,
    can_overclock,
    production_multiplier,
    can_punch,
    manual_clicks_remaining,
    manual_click_limit,
    run_earned: run_earned_remainder,
    run_earned_millions,
    run_clicks,
    lifetime_earned,
    lifetime_clicks,
    stat_cap,
    prestige_rank,
    max_rank,
    prestige_target,
    prestige_reward,
    prestige_waiting_for_round_end,
    cores,
    challenge_id,
    upgrades,
    perks,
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
  const minutesUntilPrestige = Math.ceil(
    punchesRemaining / base_per_second / 60,
  );
  const challenge = challenges.find((entry) => entry.id === challenge_id);
  const activeMech = [...upgrades]
    .reverse()
    .find((upgrade) => upgrade.level > 0);
  return (
    <NtosWindow width={440} height={650}>
      <NtosWindow.Content scrollable>
        <Section
          title="Donksoft NT Robotics Simulator"
          buttons={<Box color="label">Rank {prestige_rank}</Box>}
        >
          <Stack align="center">
            <Stack.Item>
              <Stack vertical align="center">
                <Stack.Item>
                  <Stack align="center">
                    <Stack.Item>
                      <EquipmentSprite
                        id={activeMech?.id || 'gloves'}
                        size={52}
                      />
                    </Stack.Item>
                    <Stack.Item>
                      <Icon name="arrow-right" color="label" />
                    </Stack.Item>
                    <Stack.Item>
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
                    </Stack.Item>
                  </Stack>
                </Stack.Item>
                <Stack.Item>
                  <Box color="label" fontSize="11px" textAlign="center">
                    {activeMech?.name || 'Training manipulator'}
                  </Box>
                  <Box color="average" fontSize="11px" textAlign="center">
                    Target: Chappy
                  </Box>
                </Stack.Item>
              </Stack>
            </Stack.Item>
            <Stack.Item grow>
              <Box fontSize="26px" bold>
                {format(balance)}
              </Box>
              <Box color="label">Punches · {format(per_second)}/sec</Box>
              {production_multiplier === 0 && (
                <Box color="bad">Automation paused inside storage.</Box>
              )}
              {production_multiplier === 0.5 && (
                <Box color="average">
                  Away from station and Lavaland: 50% automation.
                </Box>
              )}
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
            </Stack.Item>
          </Stack>
          <Button
            fluid
            mt={2}
            fontSize="18px"
            icon="hand-fist"
            disabled={!!saving || !can_punch || balance >= balance_cap}
            onClick={punch}
          >
            {can_punch
              ? 'Punch Chappy (+' + format(per_click) + ')'
              : manual_clicks_remaining === 0
                ? 'Manual punch limit reached'
                : 'Manual controls disabled'}
          </Button>
          <Box color="label" mt={1}>
            Manual punches this shift:{' '}
            {format(manual_click_limit - manual_clicks_remaining)}/
            {format(manual_click_limit)} · Max 10/sec
          </Box>
          {manual_clicks_remaining === 0 && (
            <NoticeBox>
              Manual punch limit reached for this shift. Your automated mechs
              can still generate punches.
            </NoticeBox>
          )}
          {!challenge && (
            <Box mt={2}>
              <Stack align="center">
                <Stack.Item grow>
                  <Box bold color={overclock_active_seconds ? 'good' : 'label'}>
                    Emergency overclock
                  </Box>
                  <ProgressBar
                    value={overclock_charge / overclock_charge_target}
                    color={
                      overclock_charge === overclock_charge_target
                        ? 'good'
                        : 'average'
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
          )}
          {!!saving && <Box color="label">Saving progress...</Box>}
          {!!pending_doubloons && (
            <NoticeBox>
              {format(pending_doubloons)} Doubloons earned, payable at round
              end.
            </NoticeBox>
          )}
          {balance >= balance_cap && (
            <Box color="average">
              Simulation credit limit reached. Requisition equipment to resume
              production.
            </Box>
          )}
          {!challenge && tab !== 'Prestige' && prestige_rank < max_rank && (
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
        {tab === 'Robotics' && (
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
            <Box color="label" mb={1}>
              Requisition the selected quantity with simulated punches.
            </Box>
            <Stack vertical>
              {upgrades.map((upgrade) => {
                const maxed = upgrade.level >= upgrade.max_level;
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
                        <Box bold>{upgrade.name}</Box>
                        <Box color="label">
                          Lv {upgrade.level}/{upgrade.max_level} · +
                          {upgrade.click_bonus || upgrade.passive_bonus}
                          {upgrade.click_bonus ? '/click' : '/sec'} base
                        </Box>
                      </Stack.Item>
                      <Stack.Item>
                        <Button
                          icon="cart-plus"
                          disabled={
                            !!saving ||
                            !upgrade.allowed ||
                            maxed ||
                            !quote.count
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
        )}
        {tab === 'Prestige' && (
          <>
            <Section title="Super Matter Core synthesis">
              <Box bold>
                Prestige rank {prestige_rank}/{max_rank}
              </Box>
              <Box color="label" mb={1}>
                +{prestige_rank * 5}% base output in normal training (rounded
                down). Synthesize one Super Matter Core per{' '}
                {format(prestige_target)} generated punches.
              </Box>
              <ProgressBar value={Math.min(1, run_earned / prestige_target)}>
                {format(run_earned)} / {format(prestige_target)}
              </ProgressBar>
              <Box color="good" bold mt={1}>
                {doubloons_per_prestige} account Doubloons per prestige, paid at
                round end.
              </Box>
              <Stack align="center" mt={1}>
                <Stack.Item>
                  <SuperMatterSprite size={44} />
                </Stack.Item>
                <Stack.Item grow>
                  Recycling the simulation resets your balance and equipment.
                  Keep Super Matter Cores, R&D upgrades, records and completed
                  drills.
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
              {!!prestige_waiting_for_round_end && (
                <NoticeBox>
                  Previous shift rewards are awaiting round-end settlement.
                  Prestige will unlock after they are settled.
                </NoticeBox>
              )}
            </Section>
            <Section
              title={'NT research & development · ' + formatCores(cores)}
            >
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
        )}
        {tab === 'Drills' && (
          <Section title="CentCom certification drills">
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
