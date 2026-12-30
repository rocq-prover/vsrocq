import { HTMLAttributes } from "react";

import classes from "./Badge.module.css";

type BadgeProps = HTMLAttributes<HTMLSpanElement>;

const Badge = ({ className, ...rest }: BadgeProps) => (
    <span
        className={[classes.Badge, className].filter(Boolean).join(" ")}
        {...rest}
    />
);

export default Badge;
