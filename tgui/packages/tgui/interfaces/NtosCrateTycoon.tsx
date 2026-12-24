import {
  Box,
  Button,
  Icon,
  NoticeBox,
  Section,
  Stack,
} from 'tgui-core/components';
import { BooleanLike } from 'tgui-core/react';

import { useBackend } from '../backend';
import { NtosWindow } from '../layouts';

type Upgrade = {
  id: string;
  name: string;
  level: number;
  max_level: number;
  cost: number;
  click_bonus: number;
  passive_bonus: number;
};

type Data = {
  available: BooleanLike;
  message?: string;
  slot: number;
  balance: number;
  balance_cap: number;
  per_click: number;
  per_second: number;
  upgrades: Upgrade[];
};

export function NtosCrateTycoon() {
  const { act, data } = useBackend<Data>();
  const {
    available,
    message,
    slot,
    balance,
    balance_cap,
    per_click,
    per_second,
    upgrades,
  } = data;

  return (
    <NtosWindow width={400} height={560}>
      <NtosWindow.Content scrollable>
        {!available ? (
          <NoticeBox>{message}</NoticeBox>
        ) : (
          <Stack vertical>
            <Stack.Item>
              <Section title="Your cargo empire">
                <Box textAlign="center">
                  <Icon name="boxes-stacked" size={3} color="average" />
                  <Box fontSize="28px" bold mt={1}>
                    {balance.toLocaleString()} crates
                  </Box>
                  <Box color="label">
                    {per_second.toLocaleString()} crates/sec
                  </Box>
                  <Button
                    fluid
                    mt={2}
                    mb={1}
                    fontSize="18px"
                    icon="box"
                    disabled={balance >= balance_cap}
                    onClick={() => act('pack')}
                  >
                    Pack a crate (+{per_click})
                  </Button>
                  {balance >= balance_cap && (
                    <Box color="average">Warehouse full! Buy an upgrade.</Box>
                  )}
                </Box>
              </Section>
            </Stack.Item>
            <Stack.Item>
              <Section title="Automation and equipment">
                <Stack vertical>
                  {upgrades.map((upgrade) => {
                    const maxed = upgrade.level >= upgrade.max_level;
                    return (
                      <Stack.Item key={upgrade.id}>
                        <Stack align="center">
                          <Stack.Item grow>
                            <Box bold>{upgrade.name}</Box>
                            <Box color="label">
                              Level {upgrade.level}/{upgrade.max_level} · +
                              {upgrade.click_bonus || upgrade.passive_bonus}
                              {upgrade.click_bonus ? '/click' : '/sec'}
                            </Box>
                          </Stack.Item>
                          <Stack.Item>
                            <Button
                              icon="cart-plus"
                              disabled={maxed || balance < upgrade.cost}
                              onClick={() =>
                                act('buy', { upgrade: upgrade.id })
                              }
                            >
                              {maxed ? 'MAX' : upgrade.cost.toLocaleString()}
                            </Button>
                          </Stack.Item>
                        </Stack>
                      </Stack.Item>
                    );
                  })}
                </Stack>
              </Section>
            </Stack.Item>
            <Stack.Item>
              <Section title={'Character slot ' + slot}>
                Progress autosaves and carries over to future shifts. Automation
                earns up to 8 hours of crates while away. Crates are virtual and
                cannot be exchanged for station credits or items.
              </Section>
            </Stack.Item>
          </Stack>
        )}
      </NtosWindow.Content>
    </NtosWindow>
  );
}
