<script>
  import { cn } from '$lib/utils.js';
  let { group = $bindable(), value, disabled = false, inset = false, class: className, children, ...restProps } = $props();
  const selected = $derived(group === value);
</script>

<label
  class={cn(
    'relative flex cursor-pointer items-center gap-3 rounded-3xl p-5 pb-6 shadow-card transition-colors has-focus-visible:outline-2 has-focus-visible:outline-ring',
    selected ? 'bg-tile-sun' : inset ? 'bg-secondary' : 'bg-card hover:bg-accent/60',
    disabled && 'cursor-not-allowed',
    className
  )}
>
  <input
    type="radio"
    bind:group
    {value}
    {disabled}
    class="absolute inset-0 m-0 size-full cursor-pointer opacity-0 disabled:cursor-not-allowed"
    {...restProps}
  />
  <span class="flex-1">{@render children?.()}</span>
  <span
    aria-hidden="true"
    class={cn('flex size-7 shrink-0 items-center justify-center rounded-full border-2', selected ? 'border-primary bg-primary' : 'border-input')}
  >
    {#if selected}<span class="size-2.5 rounded-full bg-primary-foreground"></span>{/if}
  </span>
</label>
