<script>
  import { onDestroy } from 'svelte';
  import logo from '../../assets/cheburashka.png';
  import { cheburnet, isAccessDenied } from '../ubus.js';
  import { lanMove, whenReachable } from '../uplink.js';
  import * as Card from '$lib/components/ui/card/index.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Field from '$lib/components/Field.svelte';

  let { token = $bindable(''), wizard = false, askCode = false, onDenied = () => {} } = $props();

  let net = $state(null);
  let editing = $state(false);
  let ip = $state('');
  let busy = $state(false);
  let error = $state('');
  let moved = $state('');
  let opening = $state(false);
  let stop = () => {};
  onDestroy(() => stop());

  const target = $derived(lanMove(moved, logo, location.href, wizard ? token.trim() : ''));

  async function load() {
    try {
      net = await cheburnet('check_lan_conflict');
      ip = net.suggest_ip ?? '';
      editing = net.conflict;
    } catch {
      net = {};
    }
  }
  load();

  function openWhenReady() {
    opening = true;
    stop = whenReachable(target, () => (opening = false));
  }

  async function apply() {
    error = '';
    busy = true;
    try {
      const wanted = ip.trim();
      const r = wizard
        ? await cheburnet('apply_lan_ip', { ip: wanted, token: token.trim() })
        : await cheburnet('set_lan_ip', { ip: wanted });
      moved = r.new_ip;
      openWhenReady();
    } catch (e) {
      if (isAccessDenied(e)) onDenied(apply);
      else error = e.message;
    } finally {
      busy = false;
    }
  }
</script>

{#if net}
  <Card.Root data-slot="lan-address">
    <h3 class="font-display text-xl">Адрес роутера</h3>
    {#if moved}
      <p role="status"><strong>Роутер переезжает на {moved}.</strong> {opening ? 'Страница откроется сама, обычно это до минуты.' : 'Сама страница не открылась.'}</p>
      <p>Если не открылась, выключите и включите Wi-Fi или вытащите и вставьте кабель. Потом откройте <a href={target.page}>http://{moved}/cheburnet/</a></p>
    {:else}
      {#if net.conflict}
        <p><strong>Адреса совпали.</strong> Сеть, откуда приходит интернет, занимает те же адреса ({net.wan_cidr}), и роутер не поймёт, куда отправлять данные. Дайте ему другой адрес, свободный мы уже подобрали.</p>
      {:else}
        {#if net.lan_ip}<p>Сейчас <strong>{net.lan_ip}</strong>.</p>{/if}
        <p>Меняйте, если такой же адрес у домашнего роутера или модема: с одинаковыми адресами интернет не заработает.</p>
      {/if}
      {#if editing}
        {#if askCode}
          <Field label="Код установки" hint="Напечатан в терминале после команды установки.">
            <Input type="text" bind:value={token} disabled={busy} />
          </Field>
        {/if}
        <Field label="Новый адрес" hint="Панель будет открываться по нему, запишите." {error}>
          <Input type="text" inputmode="decimal" autocomplete="off" bind:value={ip} disabled={busy} />
        </Field>
        <p class="text-sm text-muted-foreground">Все устройства отключатся на полминуты и подключатся снова.</p>
        <Button variant={net.conflict ? 'default' : 'outline'} disabled={busy || !ip.trim() || (wizard && !token.trim())} onclick={apply}>
          {#if busy}<Spinner />Меняю…{:else}Сменить адрес{/if}
        </Button>
      {:else}
        <Button variant="outline" onclick={() => (editing = true)}>Выбрать другой адрес</Button>
      {/if}
    {/if}
  </Card.Root>
{/if}
