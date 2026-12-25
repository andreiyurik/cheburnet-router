<script>
  import { untrack } from 'svelte';
  import { cheburnet } from '../ubus.js';
  import { softRisks, canOverride } from '../logic.js';
  import * as Card from '$lib/components/ui/card/index.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import * as Alert from '$lib/components/ui/alert/index.js';
  import Checkbox from '$lib/components/ui/checkbox/checkbox.svelte';
  import Field from '$lib/components/Field.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import CheckList from '$lib/components/CheckList.svelte';
  import StatusIcon from '$lib/components/StatusIcon.svelte';

  let { onReady, uplink = null, token = $bindable(''), onRefresh } = $props();

  async function connected() {
    await onRefresh();
    if (uplink?.active) await run();
  }

  async function recheck() {
    loading = true;
    await onRefresh().catch(() => {});
    await run();
  }

  let report = $state(null);
  let error = $state('');
  let loading = $state(true);
  let riskAccepted = $state(false);

  let offline = $state(untrack(() => !uplink?.active));
  const needsInternet = $derived(!!uplink && (!uplink.active || (uplink.active === 'wifi' && offline)));

  const risks = $derived(softRisks(report));
  const overridable = $derived(canOverride(report));
  const checkItems = $derived(
    (report?.checks ?? []).map((c) => ({
      mark: c.ok ? 'ok' : c.severity === 'soft' ? 'soft' : 'bad',
      text: c.detail,
      fix: c.ok ? '' : c.fix,
    }))
  );

  async function run() {
    loading = true;
    error = '';
    report = null;
    riskAccepted = false;
    try {
      report = await cheburnet('preflight');
      offline = !!report.hard_failed;
    } catch (e) {
      error = e.message;
    } finally {
      loading = false;
    }
  }

  run();
  import * as Item from '$lib/components/ui/item/index.js';
  import { Skeleton } from '$lib/components/ui/skeleton/index.js';
  import ShieldCheck from '@lucide/svelte/icons/shield-check';
</script>

<Card.Root>
  <Card.Header>
    <Card.Title>Проверка роутера</Card.Title>
    <Card.Description>Сначала убедимся, что роутер подходит, — до любых изменений на нём.</Card.Description>
  </Card.Header>

  <Card.Content>
    {#if loading}
      <Skeleton class="h-40 w-full" />
      <p class="text-muted-foreground">Проверяю…</p>
    {:else if error}
      <p class="text-destructive">Не удалось выполнить проверку: {error}</p>
      <Button variant="outline" onclick={recheck}>Повторить</Button>
    {:else if report}
      <CheckList items={checkItems} />
      {#if !report.passed}
        <p data-slot="check-legend" class="text-sm text-muted-foreground">
          {#if report.hard_failed}<span class="font-bold text-destructive">✗</span> обязательное: без этого не установить.{/if}
          {#if report.soft_failed}<span class="font-bold text-warning">!</span> железо впритык, но поставить можно.{/if}
        </p>
      {/if}

      {#if report.passed}
        <Item.Root variant="muted">
          <Item.Media variant="icon" class="text-success"><ShieldCheck /></Item.Media>
          <Item.Content>
            <Item.Title class="text-base font-semibold">Роутер подходит</Item.Title>
            <Item.Description>Все {report.total} проверок пройдены.</Item.Description>
          </Item.Content>
        </Item.Root>
        <Button size="lg" onclick={() => onReady(false, report?.vless)}>
          Продолжить
        </Button>
      {:else if overridable}
        <div>
          <p class="font-display text-2xl text-warning">Роутер слабее рекомендуемого</p>
          <p class="text-muted-foreground">Ничего на роутере не менялось.</p>
        </div>
        <p>
          Строки с «!» выше — это не «нельзя», а «впритык». Что это значит и как поправить,
          если хочется наверняка:
        </p>

        {#each risks as r}
          <div class="border-l-[3px] border-warning pl-3">
            <h3 class="font-semibold">{r.title}</h3>
            <p class="mt-1 text-sm">{r.risk}</p>
            {#if r.fixes.length > 0}
              <ul class="mt-1 list-disc pl-5 text-sm text-muted-foreground">
                {#each r.fixes as fix}<li>{fix}</li>{/each}
              </ul>
            {/if}
          </div>
        {/each}

        <p class="text-muted-foreground">Исправили — нажмите «Перепроверить». Не хотите ничего менять —
          можно установить как есть: роутер обычно работает, но стабильность не гарантируется. При сбое
          установка сама вернёт роутер в исходное состояние.</p>

        <label class="flex cursor-pointer items-start gap-3 text-sm">
          <Checkbox bind:checked={riskAccepted} class="mt-0.5" />
          <span>Я понимаю: роутер слабее требуемого, стабильность не гарантируется, продолжаю на свой
            страх и риск.</span>
        </label>
        <Button variant="outline" class="w-full" onclick={recheck}>Перепроверить</Button>
        <Button variant="destructive" size="lg" class="w-full" disabled={!riskAccepted}
                onclick={() => onReady(true, report?.vless)}>
          Всё равно установить
        </Button>
      {:else}
        <div>
          <p class="font-display text-2xl text-destructive">Пока установить нельзя</p>
          <p class="text-muted-foreground">Не пройдено {report.failed} из {report.total} проверок.
            Ничего на роутере не менялось.</p>
        </div>
        <p>Строки с ✗ выше показывают, что не так и как это исправить. Исправили — нажмите
          «Перепроверить».</p>
        <Button variant="outline" onclick={recheck}>Перепроверить</Button>
      {/if}
    {/if}
  </Card.Content>
</Card.Root>

{#if needsInternet}
  <section class="mt-6 flex flex-col gap-3.5" aria-label="Интернет для роутера">
    <Field label="Код установки" hint="Напечатан в терминале после команды установки.">
      <Input type="text" bind:value={token} />
    </Field>
    {#await import('../components/Uplink.svelte') then { default: Uplink }}
      <Uplink {uplink} {token} wizard onChanged={connected} />
    {/await}
  </section>
{:else if report}
  <div class="mt-6">
    {#await import('../components/LanAddress.svelte') then { default: LanAddress }}
      <LanAddress bind:token wizard askCode />
    {/await}
  </div>
{/if}
