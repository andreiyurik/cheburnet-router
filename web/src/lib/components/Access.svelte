<script>
  import { onDestroy, untrack } from 'svelte';
  import { cheburnet, isAccessDenied } from '../ubus.js';
  import { checkWifi, checkRootPass } from '../logic.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Field from '$lib/components/Field.svelte';
  import DetailsGroup from '$lib/components/DetailsGroup.svelte';
  import Wifi from '@lucide/svelte/icons/wifi';
  import KeyRound from '@lucide/svelte/icons/key-round';

  let { wireless, ssid, onDenied, onChanged } = $props();

  let name = $state(untrack(() => ssid ?? ''));
  let key = $state('');
  let wifiBusy = $state(false);
  let wifiError = $state('');
  let wifiNote = $state('');
  let pass = $state('');
  let again = $state('');
  let passBusy = $state(false);
  let passError = $state('');
  let passNote = $state('');
  let timer = null;
  onDestroy(() => clearInterval(timer));

  async function changeWifi() {
    wifiNote = '';
    const wanted = name.trim();
    wifiError = checkWifi(wanted, key)?.error ?? '';
    if (wifiError) return;
    wifiBusy = true;
    try {
      await cheburnet('set_wifi', { ssid: wanted, key });
      wifiNote = `Меняю Wi-Fi. Подключитесь к сети «${wanted}» с новым паролем.`;
      timer = setInterval(() => poll(wanted), 2000);
    } catch (e) {
      wifiBusy = false;
      if (isAccessDenied(e)) onDenied(changeWifi);
      else wifiError = e.message;
    }
  }

  async function poll(wanted) {
    let p;
    try {
      p = await cheburnet('install_progress');
    } catch {
      return;
    }
    if (!p.done || !timer) return;
    clearInterval(timer);
    timer = null;
    wifiBusy = false;
    if (p.result === 'ok') {
      key = '';
      wifiNote = `Wi-Fi сменён. Сеть теперь называется «${wanted}», остальные устройства подключите заново.`;
      onChanged();
    } else {
      wifiNote = '';
      wifiError = 'Wi-Fi не сменился. Попробуйте ещё раз.';
    }
  }

  async function changePass() {
    passNote = '';
    passError = checkRootPass(pass, again)?.error ?? '';
    if (passError) return;
    passBusy = true;
    try {
      await cheburnet('set_root_password', { password: pass });
      pass = again = '';
      passNote = 'Пароль сменён. В следующий раз входите с новым.';
    } catch (e) {
      if (isAccessDenied(e)) onDenied(changePass);
      else passError = e.message;
    } finally {
      passBusy = false;
    }
  }
</script>

{#snippet outcome(error, note)}
  {#if error}<p role="alert" class="text-destructive">{error}</p>{/if}
  {#if note}<p data-slot="action-note" role="status" class="rounded-2xl bg-primary px-4 py-3 text-primary-foreground">{note}</p>{/if}
{/snippet}

{#if wireless}
  <DetailsGroup icon={Wifi} summary="Имя и пароль Wi-Fi" description={ssid || 'имя не задано'}>
    <Field label="Имя сети"><Input bind:value={name} disabled={wifiBusy} /></Field>
    <Field label="Пароль Wi-Fi" hint="Не короче 8 символов. Можно оставить прежний, введите его ещё раз.">
      <Input bind:value={key} disabled={wifiBusy} autocomplete="off" />
    </Field>
    <p>Все устройства отключатся. Их нужно будет подключить заново.</p>
    <Button disabled={wifiBusy} onclick={changeWifi}>{#if wifiBusy}<Spinner />Меняю…{:else}Сменить Wi-Fi{/if}</Button>
    {@render outcome(wifiError, wifiNote)}
  </DetailsGroup>
{/if}
<DetailsGroup icon={KeyRound} summary="Пароль роутера" description="Для входа в панель и по SSH">
  <Field label="Новый пароль" hint="Не короче 8 символов.">
    <Input type="password" bind:value={pass} disabled={passBusy} autocomplete="new-password" />
  </Field>
  <Field label="Ещё раз"><Input type="password" bind:value={again} disabled={passBusy} autocomplete="new-password" /></Field>
  <Button disabled={passBusy} onclick={changePass}>{#if passBusy}<Spinner />Меняю…{:else}Сменить пароль{/if}</Button>
  {@render outcome(passError, passNote)}
</DetailsGroup>
