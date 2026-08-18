"use client";

import { useRef, useState } from "react";
import {
  BellRing,
  CheckCircle2,
  Eye,
  ImagePlus,
  Info,
  Loader2,
  Route,
  Send,
  Smartphone,
  Upload,
  X,
  Users,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import { createClient } from "@/lib/supabase/client";
import { cn, formatDateTime, formatNumber, timeAgo } from "@/lib/utils";

type Platform = "android" | "ios" | "web";

type NotificationStats = {
  totalUsers: number;
  pushEnabledUsers: number;
  usersWithTokens: number;
  totalTokens: number;
  platformCounts: Record<Platform, number>;
};

type RecentUser = {
  id: string;
  displayName: string;
  createdAt: string;
  lastSeenAt: string | null;
};

type DeliveryResponse = {
  dry_run?: boolean;
  ok?: boolean;
  error?: string;
  requested_by?: string;
  target_users?: number;
  target_tokens?: number;
  notifications_sent?: number;
  notifications_failed?: number;
  stale_tokens_pruned?: number;
  respects_preferences?: boolean;
  platforms?: string[];
};

type Props = {
  data: {
    stats: NotificationStats;
    recentUsers: RecentUser[];
  };
};

const PLATFORM_OPTIONS: Array<{ value: Platform; label: string }> = [
  { value: "android", label: "Android" },
  { value: "ios", label: "iOS" },
  { value: "web", label: "Web" },
];

const IMAGE_BUCKET = "notification-images";
const ACCEPTED_IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp"];
const MAX_IMAGE_BYTES = 5 * 1024 * 1024;
// FCM re-downloads the image on every device. Past ~1 MB, delivery on poor
// mobile connections starts dropping the image (the notification still lands,
// just without it), so warn rather than block.
const LARGE_IMAGE_BYTES = 1024 * 1024;

function parseUserIds(input: string): string[] {
  return Array.from(
    new Set(input.split(/[\s,]+/).map((value) => value.trim()).filter(Boolean))
  );
}

function parseCustomData(input: string): Record<string, unknown> | undefined {
  if (!input.trim()) {
    return undefined;
  }

  const parsed = JSON.parse(input);
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error("Custom data must be a JSON object.");
  }

  return parsed as Record<string, unknown>;
}

export default function NotificationsClient({ data }: Props) {
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [route, setRoute] = useState("home");
  const [imageUrl, setImageUrl] = useState("");
  const [customData, setCustomData] = useState("");
  const [limit, setLimit] = useState("1000");
  const [respectPreferences, setRespectPreferences] = useState(true);
  const [audienceMode, setAudienceMode] = useState<"broadcast" | "specific">("broadcast");
  const [targetUserInput, setTargetUserInput] = useState("");
  const [selectedPlatforms, setSelectedPlatforms] = useState<Platform[]>([]);
  const [activeAction, setActiveAction] = useState<"preview" | "send" | null>(null);
  const [result, setResult] = useState<DeliveryResponse | null>(null);
  const [formError, setFormError] = useState<string | null>(null);
  const [uploading, setUploading] = useState(false);
  const [uploadError, setUploadError] = useState<string | null>(null);
  const [uploadWarning, setUploadWarning] = useState<string | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const targetUserIds = parseUserIds(targetUserInput);

  async function handleImageUpload(file: File) {
    setUploadError(null);
    setUploadWarning(null);

    if (!ACCEPTED_IMAGE_TYPES.includes(file.type)) {
      setUploadError("Use a JPEG, PNG or WebP image.");
      return;
    }

    if (file.size > MAX_IMAGE_BYTES) {
      setUploadError("Image must be under 5 MB.");
      return;
    }

    setUploading(true);

    try {
      const supabase = createClient();
      const extension = file.name.split(".").pop()?.toLowerCase() || "jpg";
      const path = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${extension}`;

      const { error } = await supabase.storage.from(IMAGE_BUCKET).upload(path, file, {
        contentType: file.type,
        cacheControl: "31536000",
        upsert: false,
      });

      if (error) {
        throw error;
      }

      const {
        data: { publicUrl },
      } = supabase.storage.from(IMAGE_BUCKET).getPublicUrl(path);

      setImageUrl(publicUrl);

      if (file.size > LARGE_IMAGE_BYTES) {
        setUploadWarning(
          "Image is over 1 MB — some devices on slow connections may drop it from the notification."
        );
      }
    } catch (error) {
      setUploadError(
        error instanceof Error ? error.message : "Could not upload image. Try again."
      );
    } finally {
      setUploading(false);
      if (fileInputRef.current) {
        fileInputRef.current.value = "";
      }
    }
  }

  function clearImage() {
    setImageUrl("");
    setUploadError(null);
    setUploadWarning(null);
  }

  function togglePlatform(platform: Platform) {
    setSelectedPlatforms((current) =>
      current.includes(platform)
        ? current.filter((value) => value !== platform)
        : [...current, platform]
    );
  }

  function toggleRecentUser(userId: string) {
    const ids = parseUserIds(targetUserInput);
    const nextIds = ids.includes(userId)
      ? ids.filter((value) => value !== userId)
      : [...ids, userId];

    setAudienceMode("specific");
    setTargetUserInput(nextIds.join("\n"));
  }

  async function submitNotification(dryRun: boolean) {
    if (!title.trim() || !body.trim()) {
      setFormError("Title and message body are both required.");
      return;
    }

    if (audienceMode === "specific" && targetUserIds.length === 0) {
      setFormError("Add at least one user ID before sending to a specific audience.");
      return;
    }

    let parsedData: Record<string, unknown> | undefined;

    try {
      parsedData = parseCustomData(customData);
    } catch (error) {
      setFormError(error instanceof Error ? error.message : "Custom data is invalid.");
      return;
    }

    setFormError(null);
    setActiveAction(dryRun ? "preview" : "send");

    try {
      const response = await fetch("/api/admin/notifications", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          title,
          body,
          route,
          image_url: imageUrl,
          data: parsedData,
          limit,
          dry_run: dryRun,
          respect_preferences: respectPreferences,
          platforms: selectedPlatforms,
          user_ids: audienceMode === "specific" ? targetUserIds : undefined,
        }),
      });

      const payload = (await response.json().catch(() => null)) as DeliveryResponse | null;

      if (!response.ok) {
        setResult(payload);
        setFormError(payload?.error ?? "Notification request failed.");
        return;
      }

      setResult(payload);
    } finally {
      setActiveAction(null);
    }
  }

  return (
    <div className="grid grid-cols-1 xl:grid-cols-[minmax(0,1.6fr)_minmax(320px,0.9fr)] gap-5">
      <div className="card space-y-6">
        <div className="flex items-start justify-between gap-4">
          <div>
            <h3 className="text-lg font-semibold text-gray-900">Compose Notification</h3>
            <p className="text-sm text-gray-500 mt-1">
              Build the message, preview audience size, then send it live.
            </p>
          </div>
          <Badge variant="info">FCM broadcast</Badge>
        </div>

        <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div className="lg:col-span-2">
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Title</label>
            <input
              type="text"
              value={title}
              onChange={(event) => setTitle(event.target.value)}
              className="input"
              placeholder="New practice packs just dropped"
              maxLength={80}
            />
          </div>

          <div className="lg:col-span-2">
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Message body</label>
            <textarea
              value={body}
              onChange={(event) => setBody(event.target.value)}
              className="input min-h-[132px] resize-y"
              placeholder="Come back and keep your streak alive with today's review session."
              maxLength={240}
            />
            <p className="text-xs text-gray-400 mt-1">{body.length}/240 characters</p>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              <span className="inline-flex items-center gap-2">
                <Route className="w-4 h-4 text-gray-400" />
                App route
              </span>
            </label>
            <input
              type="text"
              value={route}
              onChange={(event) => setRoute(event.target.value)}
              className="input"
              placeholder="home"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              <span className="inline-flex items-center gap-2">
                <ImagePlus className="w-4 h-4 text-gray-400" />
                Image <span className="text-gray-400 font-normal">(optional)</span>
              </span>
            </label>

            <input
              ref={fileInputRef}
              type="file"
              accept={ACCEPTED_IMAGE_TYPES.join(",")}
              className="hidden"
              onChange={(event) => {
                const file = event.target.files?.[0];
                if (file) {
                  void handleImageUpload(file);
                }
              }}
            />

            {imageUrl ? (
              <div className="flex items-start gap-3">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src={imageUrl}
                  alt="Notification preview"
                  className="w-20 h-20 rounded-lg object-cover border border-gray-200 shrink-0"
                />
                <div className="min-w-0 flex-1">
                  <p className="text-xs text-gray-500 break-all line-clamp-2">{imageUrl}</p>
                  <button
                    type="button"
                    onClick={clearImage}
                    className="mt-1.5 inline-flex items-center gap-1 text-xs font-medium text-red-600 hover:text-red-700"
                  >
                    <X className="w-3.5 h-3.5" />
                    Remove
                  </button>
                </div>
              </div>
            ) : (
              <button
                type="button"
                onClick={() => fileInputRef.current?.click()}
                disabled={uploading}
                className="w-full flex items-center justify-center gap-2 px-4 py-3 border-2 border-dashed border-gray-300 rounded-lg text-sm text-gray-500 hover:border-gray-400 hover:text-gray-600 disabled:opacity-60 transition-colors"
              >
                {uploading ? (
                  <>
                    <Loader2 className="w-4 h-4 animate-spin" />
                    Uploading…
                  </>
                ) : (
                  <>
                    <Upload className="w-4 h-4" />
                    Upload image
                  </>
                )}
              </button>
            )}

            <input
              type="url"
              value={imageUrl}
              onChange={(event) => setImageUrl(event.target.value)}
              className="input mt-2"
              placeholder="…or paste an https:// URL"
            />

            {uploadError && <p className="text-xs text-red-600 mt-1.5">{uploadError}</p>}
            {uploadWarning && <p className="text-xs text-amber-600 mt-1.5">{uploadWarning}</p>}
            {!uploadError && !uploadWarning && (
              <p className="text-xs text-gray-400 mt-1.5">
                JPEG, PNG or WebP. Wide (2:1) images render best; keep under 1 MB.
              </p>
            )}
          </div>

          <div className="lg:col-span-2">
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Custom data payload
            </label>
            <textarea
              value={customData}
              onChange={(event) => setCustomData(event.target.value)}
              className="input min-h-[132px] resize-y font-mono text-xs"
              placeholder={'{\n  "campaign_id": "april-revival",\n  "screen": "analytics"\n}'}
            />
            <p className="text-xs text-gray-400 mt-1">
              Optional JSON object. Values are stringified before delivery.
            </p>
          </div>
        </div>

        {formError && (
          <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">
            {formError}
          </div>
        )}

        <div className="flex flex-wrap gap-3">
          <button
            type="button"
            onClick={() => submitNotification(true)}
            disabled={activeAction !== null}
            className="btn-ghost inline-flex items-center gap-2"
          >
            {activeAction === "preview" ? (
              <Loader2 className="w-4 h-4 animate-spin" />
            ) : (
              <Eye className="w-4 h-4" />
            )}
            Preview audience
          </button>
          <button
            type="button"
            onClick={() => submitNotification(false)}
            disabled={activeAction !== null}
            className="btn-primary inline-flex items-center gap-2"
          >
            {activeAction === "send" ? (
              <Loader2 className="w-4 h-4 animate-spin" />
            ) : (
              <Send className="w-4 h-4" />
            )}
            Send notification
          </button>
        </div>
      </div>

      <div className="space-y-5">
        <div className="card space-y-5">
          <div>
            <h3 className="text-lg font-semibold text-gray-900">Audience</h3>
            <p className="text-sm text-gray-500 mt-1">
              Choose whether to broadcast widely or target specific users.
            </p>
          </div>

          <div className="grid grid-cols-2 gap-2">
            {[
              { value: "broadcast", label: "All eligible users", icon: Users },
              { value: "specific", label: "Specific user IDs", icon: BellRing },
            ].map((option) => {
              const Icon = option.icon;
              const isActive = audienceMode === option.value;

              return (
                <button
                  key={option.value}
                  type="button"
                  onClick={() => setAudienceMode(option.value as "broadcast" | "specific")}
                  className={cn(
                    "rounded-2xl border px-4 py-3 text-left transition-colors",
                    isActive
                      ? "border-primary bg-primary/5 text-primary"
                      : "border-gray-200 hover:border-gray-300 text-gray-600"
                  )}
                >
                  <div className="flex items-center gap-2 font-medium">
                    <Icon className="w-4 h-4" />
                    {option.label}
                  </div>
                </button>
              );
            })}
          </div>

          {audienceMode === "broadcast" ? (
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1.5">
                Broadcast limit
              </label>
              <input
                type="number"
                min="1"
                max="5000"
                value={limit}
                onChange={(event) => setLimit(event.target.value)}
                className="input"
              />
              <p className="text-xs text-gray-400 mt-1">
                Used only for all-user broadcasts. The backend caps this at 5,000 users per send.
              </p>
            </div>
          ) : (
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1.5">
                User IDs
              </label>
              <textarea
                value={targetUserInput}
                onChange={(event) => setTargetUserInput(event.target.value)}
                className="input min-h-[120px] resize-y font-mono text-xs"
                placeholder="Paste one or more user IDs, separated by commas or new lines"
              />
              <p className="text-xs text-gray-400 mt-1">
                {formatNumber(targetUserIds.length)} selected after deduplication.
              </p>
            </div>
          )}

          <div>
            <p className="text-sm font-medium text-gray-700 mb-2">Platforms</p>
            <div className="flex flex-wrap gap-2">
              {PLATFORM_OPTIONS.map((platform) => {
                const active = selectedPlatforms.includes(platform.value);
                return (
                  <button
                    key={platform.value}
                    type="button"
                    onClick={() => togglePlatform(platform.value)}
                    className={cn(
                      "inline-flex items-center gap-2 rounded-full border px-3 py-2 text-sm transition-colors",
                      active
                        ? "border-primary bg-primary/10 text-primary"
                        : "border-gray-200 text-gray-600 hover:border-gray-300"
                    )}
                  >
                    <Smartphone className="w-4 h-4" />
                    {platform.label}
                    <span className="text-xs text-gray-400">
                      {formatNumber(data.stats.platformCounts[platform.value])}
                    </span>
                  </button>
                );
              })}
            </div>
            <p className="text-xs text-gray-400 mt-2">
              Leave empty to target every platform with registered device tokens.
            </p>
          </div>

          <label className="flex items-start gap-3 rounded-2xl border border-gray-200 px-4 py-3 cursor-pointer">
            <input
              type="checkbox"
              checked={respectPreferences}
              onChange={(event) => setRespectPreferences(event.target.checked)}
              className="mt-1 rounded border-gray-300 text-primary focus:ring-primary"
            />
            <span>
              <span className="block text-sm font-medium text-gray-900">
                Respect user preferences
              </span>
              <span className="block text-sm text-gray-500 mt-0.5">
                Only send to users who have `push_enabled` turned on.
              </span>
            </span>
          </label>

          <div className="rounded-2xl bg-gray-50 px-4 py-3 text-sm text-gray-600">
            <p className="font-medium text-gray-900">Quick reach estimate</p>
            <p className="mt-1">
              {formatNumber(data.stats.pushEnabledUsers)} users currently allow push, and{" "}
              {formatNumber(data.stats.usersWithTokens)} users have at least one registered device.
            </p>
          </div>
        </div>

        <div className="card space-y-4">
          <div className="flex items-center justify-between gap-3">
            <div>
              <h3 className="text-lg font-semibold text-gray-900">Recent Users</h3>
              <p className="text-sm text-gray-500 mt-1">
                Tap a user to add or remove them from a targeted send.
              </p>
            </div>
            <Badge variant="default">{data.recentUsers.length}</Badge>
          </div>

          <div className="space-y-2">
            {data.recentUsers.map((user) => {
              const selected = targetUserIds.includes(user.id);
              return (
                <button
                  key={user.id}
                  type="button"
                  onClick={() => toggleRecentUser(user.id)}
                  className={cn(
                    "w-full rounded-2xl border px-4 py-3 text-left transition-colors",
                    selected
                      ? "border-primary bg-primary/5"
                      : "border-gray-200 hover:border-gray-300"
                  )}
                >
                  <div className="flex items-start justify-between gap-3">
                    <div className="min-w-0">
                      <p className="font-medium text-gray-900 truncate">{user.displayName}</p>
                      <p className="text-xs text-gray-400 font-mono truncate mt-1">{user.id}</p>
                    </div>
                    {selected && <CheckCircle2 className="w-4 h-4 text-primary flex-shrink-0" />}
                  </div>
                  <div className="mt-2 flex flex-wrap gap-2 text-xs text-gray-500">
                    <span>Joined {formatDateTime(user.createdAt)}</span>
                    <span>
                      Last seen {user.lastSeenAt ? timeAgo(user.lastSeenAt) : "never"}
                    </span>
                  </div>
                </button>
              );
            })}
          </div>
        </div>

        <div className="card space-y-4">
          <div className="flex items-center gap-2">
            <Info className="w-4 h-4 text-blue-500" />
            <h3 className="text-lg font-semibold text-gray-900">Last Result</h3>
          </div>

          {!result ? (
            <p className="text-sm text-gray-500">
              Run a preview or send to see delivery counts, platform filters, and stale-token cleanup results.
            </p>
          ) : result.error ? (
            <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">
              {result.error}
            </div>
          ) : (
            <div className="space-y-3 text-sm text-gray-600">
              <div className="flex flex-wrap gap-2">
                <Badge variant={result.dry_run ? "info" : "success"}>
                  {result.dry_run ? "Preview only" : "Live send"}
                </Badge>
                <Badge variant="default">
                  {result.respects_preferences ? "Prefs respected" : "Prefs bypassed"}
                </Badge>
                {result.platforms && result.platforms.length > 0 && (
                  <Badge variant="default">{result.platforms.join(", ")}</Badge>
                )}
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div className="rounded-2xl bg-gray-50 px-4 py-3">
                  <p className="text-xs text-gray-400">Target users</p>
                  <p className="text-xl font-bold text-gray-900 mt-1">
                    {formatNumber(result.target_users ?? 0)}
                  </p>
                </div>
                <div className="rounded-2xl bg-gray-50 px-4 py-3">
                  <p className="text-xs text-gray-400">Target tokens</p>
                  <p className="text-xl font-bold text-gray-900 mt-1">
                    {formatNumber(result.target_tokens ?? 0)}
                  </p>
                </div>
              </div>

              {!result.dry_run && (
                <div className="grid grid-cols-3 gap-3">
                  <div className="rounded-2xl bg-green-50 px-4 py-3">
                    <p className="text-xs text-green-700/70">Sent</p>
                    <p className="text-xl font-bold text-green-700 mt-1">
                      {formatNumber(result.notifications_sent ?? 0)}
                    </p>
                  </div>
                  <div className="rounded-2xl bg-red-50 px-4 py-3">
                    <p className="text-xs text-red-700/70">Failed</p>
                    <p className="text-xl font-bold text-red-700 mt-1">
                      {formatNumber(result.notifications_failed ?? 0)}
                    </p>
                  </div>
                  <div className="rounded-2xl bg-amber-50 px-4 py-3">
                    <p className="text-xs text-amber-700/70">Stale pruned</p>
                    <p className="text-xl font-bold text-amber-700 mt-1">
                      {formatNumber(result.stale_tokens_pruned ?? 0)}
                    </p>
                  </div>
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
