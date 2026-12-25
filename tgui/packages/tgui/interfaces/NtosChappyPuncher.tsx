import { useState } from 'react';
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
  slot: number;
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
  can_punch: BooleanLike;
  run_earned: number;
  run_clicks: number;
  lifetime_earned: number;
  lifetime_clicks: number;
  stat_cap: number;
  prestige_rank: number;
  max_rank: number;
  prestige_target: number;
  prestige_reward: number;
  cores: number;
  challenge_id: string;
  upgrades: Upgrade[];
  perks: Perk[];
  challenges: Challenge[];
  achievements: Achievement[];
};

const tabs = ['Training', 'Prestige', 'Challenges', 'Records'] as const;
type Tab = (typeof tabs)[number];

const format = (value: number) => value.toLocaleString();

export function NtosChappyPuncher() {
  const { act, data } = useBackend<Data>();
  const [tab, setTab] = useState<Tab>('Training');
  const [quantity, setQuantity] = useState<Quantity>('1');
  const {
    available,
    message,
    slot,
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
    can_punch,
    run_earned,
    run_clicks,
    lifetime_earned,
    lifetime_clicks,
    stat_cap,
    prestige_rank,
    max_rank,
    prestige_target,
    prestige_reward,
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

  const challenge = challenges.find((entry) => entry.id === challenge_id);
  return (
    <NtosWindow width={440} height={650}>
      <NtosWindow.Content scrollable>
        <Section
          title="Exosuit sparring simulator"
          buttons={
            <Box color="label">
              Slot {slot} · Rank {prestige_rank}
            </Box>
          }
        >
          <Stack align="center">
            <Stack.Item>
              <DmIcon
                icon="icons/mob/rideables/mecha.dmi"
                icon_state="gygax"
                width="72px"
                height="72px"
                fallback={<Icon name="robot" size={3} color="average" />}
              />
            </Stack.Item>
            <Stack.Item grow>
              <Box fontSize="26px" bold>
                {format(balance)}
              </Box>
              <Box color="label">Punches · {format(per_second)}/sec</Box>
              <Box color="average">Reactor cores: {format(cores)}</Box>
              <Box color="good">
                Account Doubloons: {format(account_doubloons ?? 0)}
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
            onClick={() => act('punch')}
          >
            {can_punch
              ? 'Punch Chappy (+' + format(per_click) + ')'
              : 'Manual controls disabled'}
          </Button>
          {!!saving && <Box color="label">Saving progress...</Box>}
          {!!pending_doubloons && (
            <NoticeBox>
              {format(pending_doubloons)} Doubloons pending database
              confirmation. Saving will retry automatically.
            </NoticeBox>
          )}
          {balance >= balance_cap && (
            <Box color="average">
              Wallet full. Spend punches to resume production.
            </Box>
          )}
          {!!challenge && (
            <Box mt={1}>
              <Box color="average">
                Challenge: {challenge.name} · Normal run paused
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
              onClick={() => setTab(entry)}
            >
              {entry}
            </Tabs.Tab>
          ))}
        </Tabs>
        {tab === 'Training' && (
          <Section
            title="Mech bay"
            buttons={(['1', '5', 'max'] as const).map((amount) => (
              <Button
                key={amount}
                selected={quantity === amount}
                onClick={() => setQuantity(amount)}
              >
                {amount === 'max' ? 'Max' : '×' + amount}
              </Button>
            ))}
          >
            <Box color="label" mb={1}>
              Buy up to the selected quantity, as affordable.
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
            <Section title="Reactor rebirth">
              <Box bold>
                Prestige rank {prestige_rank}/{max_rank}
              </Box>
              <Box color="label" mb={1}>
                +{prestige_rank * 5}% base output in normal training (rounded
                down). Earn one reactor core per {format(prestige_target)}{' '}
                generated punches.
              </Box>
              <ProgressBar value={Math.min(1, run_earned / prestige_target)}>
                {format(run_earned)} / {format(prestige_target)}
              </ProgressBar>
              <Box color="good" bold mt={1}>
                {doubloons_per_prestige} account Doubloons per prestige
              </Box>
              <Box my={1}>
                Rebirth resets your balance and equipment. Keep cores, perks,
                records and completed challenges.
              </Box>
              <Button.Confirm
                fluid
                color="average"
                icon="rotate"
                disabled={!!saving || !prestige_reward || !!challenge}
                content={
                  prestige_reward
                    ? 'Prestige for ' +
                      prestige_reward +
                      ' cores + ' +
                      doubloons_per_prestige +
                      ' Doubloons'
                    : 'Prestige unavailable'
                }
                confirmContent="Reset normal training?"
                onClick={() => act('prestige')}
              />
              {!!challenge && (
                <Box color="label">Return to normal training to prestige.</Box>
              )}
            </Section>
            <Section title={'Permanent upgrades · ' + format(cores) + ' cores'}>
              <Stack vertical>
                {perks.map((perk) => (
                  <Stack.Item key={perk.id}>
                    <Stack align="center">
                      <Stack.Item grow>
                        <Box bold>
                          {perk.name} ({perk.level}/{perk.max_level})
                        </Box>
                        <Box color="label">{perk.description}</Box>
                      </Stack.Item>
                      <Stack.Item>
                        <Button
                          disabled={
                            !!challenge ||
                            perk.level >= perk.max_level ||
                            cores < perk.cost
                          }
                          onClick={() => act('buy_perk', { perk: perk.id })}
                        >
                          {perk.level >= perk.max_level
                            ? 'MAX'
                            : perk.cost + ' cores'}
                        </Button>
                      </Stack.Item>
                    </Stack>
                  </Stack.Item>
                ))}
              </Stack>
              <Box color="label" mt={1}>
                Permanent upgrades are disabled during challenges.
              </Box>
            </Section>
          </>
        )}
        {tab === 'Challenges' && (
          <Section title="Pilot certification trials">
            <Box color="label" mb={1}>
              Start a separate training run with special restrictions and earn a
              one-time reactor core reward. Your normal run is paused and
              restored on completion or abandonment.
            </Box>
            {challenge ? (
              <Section title={challenge.name}>
                <Box>{challenge.description}</Box>
                <Box my={1}>Reward: {challenge.reward} cores</Box>
                <Button
                  fluid
                  color="good"
                  disabled={run_earned < challenge.goal}
                  icon="check"
                  onClick={() => act('claim_challenge')}
                >
                  Claim reward and return
                </Button>
                <Button.Confirm
                  fluid
                  color="bad"
                  content="Abandon challenge"
                  confirmContent="Discard challenge progress?"
                  onClick={() => act('abandon_challenge')}
                />
              </Section>
            ) : (
              challenges.map((entry) => (
                <Section key={entry.id} title={entry.name}>
                  <Box>{entry.description}</Box>
                  <Box color="label" my={1}>
                    Generate {format(entry.goal)} punches · {entry.reward} cores
                  </Box>
                  <Button.Confirm
                    fluid
                    disabled={!entry.can_start}
                    color={entry.completed ? 'good' : undefined}
                    content={entry.completed ? 'Completed' : 'Begin trial'}
                    confirmContent="Pause normal training?"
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
            <Section title="Pilot records">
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
                {run_earned >= stat_cap ? '+' : ''}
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
                'Achievements · ' +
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
          Progress autosaves to the database per account and character slot.
          Automation runs only on a powered PDA you possess while connected
          during a round. Offline time gives no punches. Prestige awards account
          Doubloons.
        </Box>
      </NtosWindow.Content>
    </NtosWindow>
  );
}
