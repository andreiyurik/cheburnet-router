<script>
  import Button from '$lib/components/ui/button/button.svelte';
  import LogIn from '@lucide/svelte/icons/log-in';
  let { text, onLogin } = $props();
</script>

<div data-slot="login-gate" class="flex flex-col gap-3 rounded-3xl bg-card p-5 shadow-card">
  <p>{text}</p>
  <Button size="lg" onclick={onLogin}><LogIn />Войти</Button>
</div>
