import { ButtonHTMLAttributes, forwardRef } from "react";

import classes from "./Button.module.css";

type ButtonAppearance = "primary" | "secondary" | "icon";

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & {
    appearance?: ButtonAppearance;
};

const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
    { appearance = "primary", className, type = "button", ...rest },
    ref,
) {
    const classNames = [classes.Button, classes[appearance], className]
        .filter(Boolean)
        .join(" ");

    return <button ref={ref} type={type} className={classNames} {...rest} />;
});

export default Button;
