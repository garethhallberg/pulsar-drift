# Crop a sample in Pulsar Drift 0.7

We'll take **2.082 seconds** from the middle of *Witch & Wardrobe*, a 38.485-second recording. You'll hear the cut on its own, then decide whether to keep it in the project or save a WAV.

**Already highlighted the right section?** Press **Space** to hear it. When playback stops, click **Crop to selection** below the waveform to keep that section on the current layer. Press **⌘S** to save the project. If you only want a WAV, skip straight to [Save a separate sample](#save-a-separate-sample).

## 1. Find the sound

1. In **Layers**, select the layer you want to crop and click **Edit waveform**. If you already made a new layer, use that one.
2. Choose **Sample** at the top of the right panel. You can switch from **Extend** without losing the selection.
3. Drag across the sound you want to **keep**. The two handles mark its start and end. In this example, the readout below the waveform should look like this.

   | Start | End | Duration |
   | --- | --- | --- |
   | 17.251 s | 19.333 s | 2.082 s |

4. Press **Space** or click **Play selection**. You'll hear this layer alone, once, from the first handle to the second. Press **Space** again to stop early.

## 2. Fine-tune the cut

Click anywhere on the waveform to place a white playhead without changing the cut. Press **Space** to listen from there. Clear the playhead with the × beside its time to hear the whole cut again.

Click **Fit selection** to fill the editor with the highlighted audio. Zoom out one step if you need space to move a handle outwards.

- **Too much lead-in?** Drag the left handle to the right. The end stays put.
- **Missing the first syllable or attack?** Drag the left handle slightly earlier.
- **Hearing the next sound?** Drag the right handle left.
- **Need a tiny adjustment?** Use the arrows beside **Start** and **End** under **Selection in frames**. Alternatively, press **⌃⌥←** or **⌃⌥→** to move the start. Add **Shift** to move the end. Each step moves one stereo frame. At 48 kHz, 48 frames equal 1 ms.
- **Hearing a click at the cut?** Try **Snap to zero crossings**, then listen again. It can move either boundary by up to 10 ms, so skip this if exact timing matters.

Press **Space** after each adjustment. Use **Loop selection** to hear the cut repeatedly. Stop the loop before editing. For a final check, use **Play selection** so the loop crossfade doesn't hide the ending.

### If the middle sounds too quiet

In this example the fade-in is **1.576 s** and the fade-out is **0.803 s**. Together they cover 2.379 s, so they overlap by **0.297 s** on a 2.082-second selection. The sound never reaches full level.

On the layer you're cropping, start with both fade sliders at zero. Listen, then add a few milliseconds at either end if needed. Drag the orange circles on the waveform to adjust the fades. The orange slopes show which parts will fade. Adjusting a slider changes that layer's fades immediately.

## 3. Keep the crop in your project

With playback stopped, choose **one** of these actions.

| What you want | What to click |
| --- | --- |
| Keep the selected section on this layer | **Crop to selection** (⌘T), below the waveform |
| Keep the full layer and make a second layer from the cut | **New layer**, once |
| Make this section repeat on the current layer | **Set loop to selection** in the Sample panel |

**Crop to selection** changes the layer's playback boundaries. Click **Fit all** and you'll still see the rest of the recording dimmed. That's expected. The source file is untouched. If **Crop to selection** is greyed out after playback stops, check whether the selection already matches the **Loop points** readout.

Press **⌘S** to save. Use **⌘Z** to undo a trim. **Reset trim** restores the full recording and clears fades and reverse.

When you return to **Layers**, Space plays the whole scene. If you made a new layer, the original can still play from the beginning. Solo the cropped layer or mute the original to hear the cut by itself.

## Save a separate sample

You can export the highlighted range without trimming the layer.

1. Stay in the waveform editor. Click **Export** (⌘E) and choose **Selection**.
2. Leave **Bake loop crossfade into WAV** off for the full cut. Baking the crossfade shortens the file by the overlap.
3. Use **24-bit PCM** and **48 kHz**. At normal speed, this example gives you a 2.082-second stereo WAV. The export includes the layer's fades, speed and direction.
4. Click **Export WAV…** and choose a new filename. To keep it in Drift instead, enable **Save in sample library**, give it a name and click **Save sample**. Open the library with **⌘L**.
