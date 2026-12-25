<script>
  import { untrack } from 'svelte';
  import { cheburnet } from '../ubus.js';
  import { plainName } from '../panel.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import RadioCard from '$lib/components/ui/radio-card/radio-card.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Flag from './panel/Flag.svelte';

  let { url, token = '', server = $bindable('') } = $props();

  let servers = $state(null);
  let skipped = $state(0);
  let busy = $state(false);
  let error = $state('');
  let loaded = untrack(() => (server ? url : ''));

  $effect(() => {
    if (url === loaded) return;
    loaded = '';
    servers = null;
    server = '';
    error = '';
  });

  async function load() {
    error = '';
    if (!token.trim()) {
      error = 'Сначала введите код установки, поле внизу страницы.';
      return;
    }
    busy = true;
    const wanted = url;
    try {
      const r = await cheburnet('setup_subscription', { url: wanted, token: token.trim() });
      if (wanted !== url) return;
      loaded = wanted;
      servers = r.servers;
      skipped = r.skipped;
      if (!servers.includes(server)) server = servers[0];
    } catch (e) {
      error = e.message;
    } finally {
      busy = false;
    }
  }
</script>

<div data-slot="subscription" class="flex flex-col gap-3">
  {#if servers}
    <p>Серверов в подписке: {servers.length}. Выберите, с какого начать. Остальные сохранятся в запас.</p>
    <div role="radiogroup" aria-label="Сервер" class="flex flex-col gap-2">
      {#each servers as name (name)}
        <RadioCard inset bind:group={server} value={name}>
          <span class="flex items-center gap-3"><Flag {name} /><span class="font-semibold wrap-anywhere">{plainName(name)}</span></span>
        </RadioCard>
      {/each}
    </div>
    {#if skipped}<p class="text-sm text-muted-foreground">Ещё {skipped} роутер не умеет: они на другом протоколе.</p>{/if}
  {:else}
    <p>{server ? `Выбран сервер «${plainName(server)}».` : 'Это подписка: роутер скачает из неё список серверов и будет обновлять его раз в сутки.'}</p>
    <Button variant="outline" disabled={busy} onclick={load}>{#if busy}<Spinner />Скачиваю список…{:else}{server ? 'Выбрать другой' : 'Показать серверы'}{/if}</Button>
  {/if}
  {#if error}<p role="alert" class="text-destructive">{error}</p>{/if}
</div>
