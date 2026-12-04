<script setup>
import Button from 'dashboard/components-next/button/Button.vue';
import ButtonGroup from 'dashboard/components-next/buttonGroup/ButtonGroup.vue';
import CopilotNudge from 'dashboard/components-next/copilot/CopilotNudge.vue';
import { useUISettings } from 'dashboard/composables/useUISettings';
import {
  useCopilotDot,
  COPILOT_OPEN_SOURCES,
} from 'dashboard/composables/useCopilotDot';
import { computed, watch } from 'vue';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import { useMapGetter } from 'dashboard/composables/store';
import { useKeyboardEvents } from 'dashboard/composables/useKeyboardEvents';
import {
  useContactSidebar,
  useEmbeddedConversation,
} from 'dashboard/composables/useEmbeddedConversation';

const currentAccountId = useMapGetter('getCurrentAccountId');
const isFeatureEnabledonAccount = useMapGetter(
  'accounts/isFeatureEnabledonAccount'
);

const showCopilotTab = computed(() =>
  isFeatureEnabledonAccount.value(currentAccountId.value, FEATURE_FLAGS.CAPTAIN)
);

const { uiSettings } = useUISettings();
const embedded = useEmbeddedConversation();
const { toggleContactSidebar, openCopilotPanel } = useContactSidebar();
const { showDot, trackDotShown, openCopilot } = useCopilotDot();
const isCopilotPanelOpen = computed(
  () => uiSettings.value.is_copilot_panel_open
);

// Embedded conversations keep the contact sidebar in view-local state, so they open the
// panel through useContactSidebar. Elsewhere openCopilot also tracks and dismisses the nudge.
const handleCopilotClick = () => {
  if (embedded.value || isCopilotPanelOpen.value) {
    openCopilotPanel();
    return;
  }
  openCopilot(COPILOT_OPEN_SOURCES.SIDEBAR_TAB);
};

const showCopilotDot = computed(
  () => showCopilotTab.value && showDot.value && !isCopilotPanelOpen.value
);
watch(
  showCopilotDot,
  isDotVisible => {
    if (isDotVisible) trackDotShown(COPILOT_OPEN_SOURCES.SIDEBAR_TAB);
  },
  { immediate: true }
);
const keyboardEvents = {
  'Alt+KeyO': {
    action: toggleContactSidebar,
  },
};
useKeyboardEvents(keyboardEvents);
</script>

<template>
  <div class="contents">
    <ButtonGroup
      v-if="showCopilotTab"
      class="flex flex-col justify-center items-center absolute top-36 xl:top-24 ltr:right-2 rtl:left-2 bg-n-solid-2/90 backdrop-blur-lg border border-n-weak/50 rounded-full gap-1.5 p-1.5 shadow-sm transition-shadow duration-200 hover:shadow !z-20"
    >
      <CopilotNudge :show="showCopilotDot">
        <Button
          v-tooltip.bottom="$t('CONVERSATION.SIDEBAR.COPILOT')"
          ghost
          slate
          sm
          class="!rounded-full transition-all duration-[250ms] ease-out active:!scale-95 active:duration-75"
          :class="{
            'bg-n-alpha-2 !text-n-iris-9 active:!brightness-105 active:shadow-sm':
              isCopilotPanelOpen,
          }"
          icon="i-woot-captain"
          @click="handleCopilotClick"
        />
      </CopilotNudge>
    </ButtonGroup>
  </div>
</template>
