"use client";

import Image from "next/image";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useRef, useState, type KeyboardEvent } from "react";

const links = [
  { href: "/", label: "Home" },
  { href: "/about", label: "About Sam" },
  { href: "/tc27", label: "Explore TC27" },
  { href: "/guides", label: "Free guides" },
  { href: "/reviews", label: "Reviews & Progress" },
  { href: "/sign-in", label: "Student sign in" },
];

function focusMainHeading() {
  const main = document.getElementById("main-content");
  const heading = main?.querySelector("h1");
  if (heading) {
    heading.tabIndex = -1;
    heading.focus();
  } else {
    main?.focus();
  }
}

export function SiteHeader() {
  const pathname = usePathname();
  const [expanded, setExpanded] = useState(false);
  const menuButton = useRef<HTMLButtonElement>(null);
  const focusMainAfterNavigation = useRef(false);

  useEffect(() => {
    if (!focusMainAfterNavigation.current) return;
    focusMainAfterNavigation.current = false;
    focusMainHeading();
  }, [pathname]);

  function chooseDestination(href: string) {
    if (!expanded) return;
    setExpanded(false);
    if (href === pathname) {
      focusMainHeading();
    } else {
      focusMainAfterNavigation.current = true;
    }
  }

  function dismissMenu(event: KeyboardEvent<HTMLElement>) {
    if (event.key !== "Escape" || !expanded) return;
    setExpanded(false);
    menuButton.current?.focus();
  }

  return (
    <header className="site-header" onKeyDown={dismissMenu}>
      <div className="container header-row">
        <Link
          className="brand"
          href="/"
          aria-label="TradeCortex home"
          onNavigate={() => chooseDestination("/")}
        >
          <Image
            src="/brand/tradecortex-monogram.webp"
            width={36}
            height={36}
            alt=""
            unoptimized
          />
          <span className="wordmark">
            Trade<span>Cortex</span>
          </span>
        </Link>
        <button
          ref={menuButton}
          className="button button-outline menu-toggle"
          type="button"
          aria-expanded={expanded}
          aria-controls="academy-navigation"
          onClick={() => setExpanded((current) => !current)}
        >
          Menu
        </button>
        <nav
          aria-label="Academy"
          className="academy-nav"
          data-expanded={expanded}
          id="academy-navigation"
        >
          {links.map(({ href, label }) => (
            <Link
              key={href}
              href={href}
              aria-current={pathname === href ? "page" : undefined}
              className={href === "/sign-in" ? "button button-outline" : "nav-link"}
              onNavigate={() => chooseDestination(href)}
            >
              {label}
            </Link>
          ))}
        </nav>
      </div>
    </header>
  );
}
