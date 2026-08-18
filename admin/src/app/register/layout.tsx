import type { Metadata } from "next";
import { noindexMetadata } from "@/lib/seo";

export const metadata: Metadata = noindexMetadata("Register your organisation");

export default function RegisterLayout({ children }: { children: React.ReactNode }) {
  return <>{children}</>;
}
