"use client";

import { useRouter, useSearchParams } from "next/navigation";
import type { MoodPreset } from "@/types";

interface MoodSelectorProps {
  presets: MoodPreset[];
  activeMoodId: string | null;
}

export default function MoodSelector({ presets, activeMoodId }: MoodSelectorProps) {
  const router = useRouter();
  const searchParams = useSearchParams();

  const handleSelect = (id: string) => {
    const params = new URLSearchParams(searchParams.toString());
    params.set("mood_id", id);
    router.push(`/?${params.toString()}`);
  };

  return (
    <div className="flex flex-wrap gap-2" role="group" aria-label="気分を選択">
      {presets.map((preset) => (
        <button
          key={preset.id}
          onClick={() => handleSelect(preset.id)}
          data-active={preset.id === activeMoodId}
          className="mood-chip"
          aria-pressed={preset.id === activeMoodId}
        >
          {preset.label}
        </button>
      ))}
    </div>
  );
}
