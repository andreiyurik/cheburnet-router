<script>
  import { flagFor } from '$lib/panel.js';
  import Sticker from './Sticker.svelte';
  let { name } = $props();
  const flag = $derived(flagFor(name));
</script>

{#if !flag}
  <Sticker kind="world" />
{:else}
  <svg data-slot="flag" viewBox="0 0 60 40" class="h-9 w-13 shrink-0 -rotate-3 rounded-md" aria-hidden="true">
    {#if flag.bands}
      {#each flag.bands as color, i}
        {@const n = flag.bands.length}
        {#if flag.vertical}
          <rect x={(60 / n) * i} width={60 / n + 0.5} height="40" fill={color} />
        {:else}
          <rect y={(40 / n) * i} width="60" height={40 / n + 0.5} fill={color} />
        {/if}
      {/each}
    {:else}
      <rect width="60" height="40" fill={flag.field} />
      <path d="M22 0v40M0 20h60" stroke={flag.cross} stroke-width={flag.inner ? 12 : 9} />
      {#if flag.inner}<path d="M22 0v40M0 20h60" stroke={flag.inner} stroke-width="6" />{/if}
    {/if}
    <rect x="1.5" y="1.5" width="57" height="37" rx="6" fill="none" stroke="#3b2219" stroke-width="3" />
  </svg>
{/if}
