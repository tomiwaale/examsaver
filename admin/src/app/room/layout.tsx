import type { Metadata } from "next";
import { noindexMetadata } from "@/lib/seo";

/**
 * Guest quiz rooms are one-off, token-scoped URLs. They must never be indexed —
 * the token is the only thing gating access to the room.
 */
export const metadata: Metadata = noindexMetadata("Quiz room");

export default function RoomLayout({ children }: { children: React.ReactNode }) {
  return <>{children}</>;
}
