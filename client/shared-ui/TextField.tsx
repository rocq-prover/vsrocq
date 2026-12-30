import { InputHTMLAttributes, ReactNode, forwardRef } from "react";

import classes from "./TextField.module.css";

type TextFieldProps = InputHTMLAttributes<HTMLInputElement> & {
    startIcon?: ReactNode;
};

const TextField = forwardRef<HTMLInputElement, TextFieldProps>(
    function TextField({ startIcon, className, ...rest }, ref) {
        return (
            <div
                className={[classes.TextField, className]
                    .filter(Boolean)
                    .join(" ")}
            >
                {startIcon && (
                    <span className={classes.StartIcon}>{startIcon}</span>
                )}
                <input ref={ref} className={classes.Input} {...rest} />
            </div>
        );
    },
);

export default TextField;
