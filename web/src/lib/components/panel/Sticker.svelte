<script>
  let { kind } = $props();
</script>

{#snippet eyes(y)}
  <g fill="#3b2219" stroke="none"><circle cx="19" cy={y} r="2.1" /><circle cx="29" cy={y} r="2.1" /></g>
  <path d="M21 {y + 4.5}q3 3.6 6 0" />
{/snippet}

<svg viewBox="0 0 48 48" class="size-13 shrink-0" fill="none" stroke="#3b2219" stroke-width="2.4"
     stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
  {#if kind === 'car'}
    <path fill="#4aa3df" d="M3 34v-9q0-3 5-4l6-1 7-10h14l7 11q4 1 4 5v8z" />
    <path fill="#e8f7ff" d="M19 20l5-6h4v6zM32 14h2l4 6h-6z" />
    <circle cx="14" cy="35" r="5.4" fill="#4a4550" /><circle cx="36" cy="35" r="5.4" fill="#4a4550" />
  {:else if kind === 'shield'}
    <path fill="#ff8b6b" d="M24 5c5 4 10 5 16 5 0 16-4 27-16 33C12 37 8 26 8 10c6 0 11-1 16-5z" />{@render eyes(21)}
  {:else if kind === 'orange'}
    <circle cx="24" cy="27" r="16" fill="#ff9d3c" /><path fill="#7cc47f" d="M24 12c1-6 6-8 12-7-1 6-6 9-12 7z" />{@render eyes(26)}
  {:else}
    <circle cx="24" cy="24" r="17" fill="#8fd0f2" />
    <path fill="#7cc47f" d="M12 14c6-2 9 1 8 5s-6 3-7 8c-4-3-5-8-1-13zM30 27c5-2 9 0 8 4-2 4-6 7-9 7-2-4-2-9 1-11z" />
  {/if}
</svg>
